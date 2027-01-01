@Tags(['live'])
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/tags.dart';
import 'package:kapy_notes/data/task_library.dart';
import 'package:kapy_notes/sync/account.dart';
import 'package:kapy_notes/sync/auth_api.dart';
import 'package:kapy_notes/sync/doc_store.dart';
import 'package:kapy_notes/sync/key_store.dart';
import 'package:kapy_notes/sync/link.dart';
import 'package:kapy_notes/sync/link_api.dart';
import 'package:kapy_notes/sync/link_flow.dart';
import 'package:kapy_notes/sync/sync_api.dart';
import 'package:kapy_notes/sync/sync_state.dart';

/// Linking a device against a real server: a local one on loopback
/// (~/.capy/work/KAPY-201/build/local-server.md), with a throwaway account.
/// Never production, never a real account.
///
///   KAPYNOTES_LINK_E2E_URL=http://127.0.0.1:55499/ \
///   KAPYNOTES_LINK_E2E_TOKEN=`<throwaway-session>` \
///   flutter test --tags live test/sync/live_link_test.dart
class _Store extends LocalStore {
  _Store() : super(fileName: 'live-link.json');
  @override
  Future<void> load() async {}
  @override
  Future<void> flush() async {}
  @override
  void put(String key, Object? value) => data[key] = value;
}

class _Device {
  _Device(
    Uri base, {
    required String name,
    required String agent,
    required this.platform,
  }) {
    store = _Store();
    notes = NotesStore(store);
    keys = KeyStore(InMemorySecureStore());
    final state = SyncState(store);
    account =
        Account(
            auth: HttpAuthApi(baseUrl: base),
            syncApi: (token) => HttpSyncApi(
              baseUrl: base,
              token: () async => token,
              deviceId: state.deviceId,
              keyGeneration: () => state.keyGeneration,
            ),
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
            linkApi: HttpLinkApi(baseUrl: base, userAgent: () async => agent),
          )
          ..deviceName = ((_) async => name)
          ..appVersion = (() async => '1.36.0')
          ..devicePlatform = platform;
  }

  final String platform;
  late final _Store store;
  late final NotesStore notes;
  late final KeyStore keys;
  late final Account account;
}

Future<LinkView> _until(
  ValueListenable<LinkView> link,
  bool Function(LinkView view) test,
) async {
  if (test(link.value)) return link.value;
  final done = Completer<LinkView>();
  void check() {
    if (test(link.value) && !done.isCompleted) done.complete(link.value);
  }

  link.addListener(check);
  try {
    return await done.future.timeout(const Duration(seconds: 60));
  } on TimeoutException {
    fail('stuck at ${link.value.phase} ${link.value.failure}');
  } finally {
    link.removeListener(check);
  }
}

void main() {
  final url = Platform.environment['KAPYNOTES_LINK_E2E_URL'] ?? '';
  final token = Platform.environment['KAPYNOTES_LINK_E2E_TOKEN'] ?? '';
  if (url.isEmpty || token.isEmpty) {
    test('live link', () {}, skip: 'set KAPYNOTES_LINK_E2E_URL and _TOKEN');
    return;
  }
  final base = Uri.parse(url);
  if (base.host != '127.0.0.1' && base.host != 'localhost') {
    test('live link', () {}, skip: 'only a local server');
    return;
  }

  late _Device mac;

  setUpAll(() async {
    mac = _Device(
      base,
      name: 'Test Mac',
      agent: 'KapyNotes/1.36.0 (Macintosh; macos)',
      platform: 'macos',
    );
    final session = await HttpAuthApi(baseUrl: base).checkSession(token);
    expect(session, isA<SessionActive>());
    await mac.keys.writeToken(token);
    await mac.keys.writeUser((session as SessionActive).user);
    await mac.notes.load();
    await mac.account.restore();
    if (mac.account.state == AccountState.needsProfile) {
      expect(await mac.account.updateProfile(name: 'Throwaway'), isTrue);
    }
    if (mac.account.state == AccountState.needsPassphrase) {
      await mac.account.createPassphrase('a throwaway passphrase');
    }
    expect(mac.account.state, AccountState.ready);
    mac.store.put('theme.v1', 'dusk');
  });

  Future<void> linked(_Device phone, LinkView done) async {
    expect(done.phase, LinkPhase.done);
    expect(phone.account.state, AccountState.ready);
    expect(phone.account.user!.email, mac.account.user!.email);
    expect(await phone.keys.readMasterKey(), await mac.keys.readMasterKey());
    expect(await phone.keys.readToken(), isNot(token));
    expect(phone.store.data['theme.v1'], 'dusk');
  }

  test(
    'a computer offers, a new phone scans: offer, join, approve, collect',
    () async {
      final phone = _Device(
        base,
        name: 'Test iPhone',
        agent: 'KapyNotes/1.36.0 (iPhone; ios)',
        platform: 'ios',
      );
      await phone.notes.load();
      await phone.account.restore();
      expect(phone.account.state, AccountState.signedOut);

      final approve = mac.account.links!.approving();
      await approve.offer();
      expect(approve.value.phase, LinkPhase.showing);
      final join = phone.account.links!.joining();
      expect(await join.readScanned(approve.value.code!.url), isTrue);
      expect(join.value.peer!.platform, 'Mac');
      final asking = await _until(approve, (v) => v.phase == LinkPhase.asking);
      expect(asking.peer!.platform, 'iPhone');
      expect(asking.peer!.name, 'Test iPhone');
      await approve.approve(copySettings: true);
      await linked(
        phone,
        await _until(
          join,
          (v) => v.phase == LinkPhase.done || v.phase == LinkPhase.failed,
        ),
      );
      await _until(approve, (v) => v.phase == LinkPhase.done);
      expect(phone.account.settingsCameAcross, isTrue);
    },
  );

  test('a new computer shows, the computer types it', () async {
    final pc = _Device(
      base,
      name: 'Test ThinkPad',
      agent: 'KapyNotes/1.36.0 (Linux; linux)',
      platform: 'linux',
    );
    await pc.notes.load();
    await pc.account.restore();
    final join = pc.account.links!.joining();
    await join.show();
    expect(join.value.phase, LinkPhase.showing);
    final approve = mac.account.links!.approving();
    await approve.readTyped(join.value.code!.typed.toLowerCase());
    final asking = await _until(
      approve,
      (v) => v.phase == LinkPhase.asking || v.phase == LinkPhase.failed,
    );
    expect(asking.phase, LinkPhase.asking);
    expect(asking.peer!.platform, 'Linux computer');
    await _until(join, (v) => v.phase == LinkPhase.claimed);
    await approve.approve(copySettings: true);
    await linked(
      pc,
      await _until(
        join,
        (v) => v.phase == LinkPhase.done || v.phase == LinkPhase.failed,
      ),
    );
  });

  test(
    'a phone signs in with a typed code and can then link other devices',
    () async {
      Future<_Device> fresh({required bool phone}) async {
        final device = _Device(
          base,
          name: phone ? 'Test iPhone' : 'Test Mac',
          agent: phone
              ? 'KapyNotes/1.44.0 (iPhone; ios)'
              : 'KapyNotes/1.44.0 (Macintosh; macos)',
          platform: phone ? 'ios' : 'macos',
        );
        await device.notes.load();
        await device.account.restore();
        expect(device.account.state, AccountState.signedOut);
        return device;
      }

      Future<void> pair(_Device owner, _Device device, LinkVia via) async {
        final approve = owner.account.links!.approving();
        final join = device.account.links!.joining();
        if (via == LinkVia.theyScanned) {
          await approve.offer();
          expect(await join.readScanned(approve.value.code!.url), isTrue);
        } else {
          await join.show();
          final code = join.value.code!;
          if (via == LinkVia.typed) {
            await approve.readTyped(code.typed);
          } else {
            expect(await approve.readScanned(code.url), isTrue);
          }
        }
        final asking = await _until(
          approve,
          (v) => v.phase == LinkPhase.asking || v.phase == LinkPhase.failed,
        );
        expect(asking.phase, LinkPhase.asking);
        expect(asking.via, via);
        expect(device.account.state, AccountState.signedOut);
        await approve.approve(copySettings: true);
        await linked(
          device,
          await _until(
            join,
            (v) => v.phase == LinkPhase.done || v.phase == LinkPhase.failed,
          ),
        );
        await _until(approve, (v) => v.phase == LinkPhase.done);
      }

      final phone = await fresh(phone: true);
      await pair(mac, phone, LinkVia.typed);
      await pair(phone, await fresh(phone: true), LinkVia.theyScanned);
      for (final mobile in [true, false]) {
        await pair(phone, await fresh(phone: mobile), LinkVia.scanned);
        await pair(phone, await fresh(phone: mobile), LinkVia.typed);
      }
    },
  );

  test('a second claim from another account voids it', () async {
    final other = Platform.environment['KAPYNOTES_LINK_E2E_TOKEN2'] ?? '';
    if (other.isEmpty) return markTestSkipped('set KAPYNOTES_LINK_E2E_TOKEN2');
    final pc = _Device(
      base,
      name: 'Test Desktop',
      agent: 'KapyNotes/1.36.0 (Windows; windows)',
      platform: 'windows',
    );
    await pc.notes.load();
    await pc.account.restore();
    final join = pc.account.links!.joining();
    await join.show();
    final approve = mac.account.links!.approving();
    await approve.readScanned(join.value.code!.url);
    await _until(approve, (v) => v.phase == LinkPhase.asking);
    final read = parseLinkCodeUrl(join.value.code!.url)!;
    await expectLater(
      HttpLinkApi(baseUrl: base).claim(
        token: other,
        linkId: read.linkId,
        name: 'Stranger',
        proof: (await qrLinkKeys(read.secret, read.linkId)).proof,
      ),
      throwsA(
        isA<LinkApiException>().having(
          (e) => e.failure,
          'failure',
          LinkFailure.twoDevices,
        ),
      ),
    );
    await _until(approve, (v) => v.failure == LinkFailure.twoDevices);
    await _until(join, (v) => v.failure == LinkFailure.twoDevices);
    expect(pc.account.state, AccountState.signedOut);
  });
}
