import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:cryptography_plus/cryptography_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kapy_notes/mcp/mcp_service.dart';
import 'package:kapy_notes/sync/key_wrap.dart';
import 'package:kapy_notes/sync/mcp_web_api.dart';

import 'mcp_test_helpers.dart';

/// Changes an assistant on the web asked for while no device answered: the
/// server keeps them sealed to the account, and the next device to open
/// Kapy Notes makes them.
void main() {
  late McpFixture f;
  late McpService service;
  late FakeWebApi web;
  DateTime? syncedAt;
  late Directory scratch;

  const promised = '6f1c2a3b-4d5e-4f60-8a7b-9c0d1e2f3a4b';

  setUp(() async {
    f = McpFixture();
    web = FakeWebApi()..grants_ = [webGrant('g1')];
    await web.unlock();
    syncedAt = DateTime.now().subtract(const Duration(hours: 1));
    final temp = await Directory.systemTemp.createTemp('mcp-waiting');
    addTearDown(() => temp.delete(recursive: true));
    scratch = Directory('${temp.path}/kapy-mcpb');
    service = McpService(
      store: f.store,
      secrets: MemorySecrets(),
      library: f.library,
      web: () => web,
      appVersion: () async => '1.35.32',
      scratch: () async => scratch,
      caughtUpAt: () => syncedAt,
    );
    await service.load();
  });
  tearDown(() => service.dispose());

  Future<void> catchUp() async {
    syncedAt = DateTime.now();
    service.accountChanged();
    await pumpEventQueue();
  }

  test('they are made once this device has caught up, with Undo, and go '
      'from the server', () async {
    await web.wait(
      waitingCall('update_note', {'id': f.plain, 'archived': true}),
    );
    await web.wait(
      waitingCall('create_note', {'title': 'Groceries'}, note: promised),
    );
    await web.wait(
      waitingCall('append_to_note', {'id': promised, 'text': 'oat milk'}),
    );
    await pumpEventQueue();
    expect(web.claims, 0);

    await catchUp();
    expect(f.notes.byId(f.plain)!.isArchived, isTrue);
    expect(f.notes.byId(promised)!.body, 'Groceries\noat milk');
    expect(web.waiting, isEmpty);
    expect(web.taken, ['w1', 'w2', 'w3']);
    expect(service.activity.map((entry) => entry.app), everyElement('ChatGPT'));
    expect(service.activity.map((entry) => entry.refused), everyElement(false));
    final archived = service.activity.last;
    expect(archived.client, McpService.webClient('g1'));
    expect(service.canUndo(archived), isTrue);
    service.undo(archived);
    expect(f.notes.byId(f.plain)!.isArchived, isFalse);
  });

  test('nothing is made before the account\'s key is unlocked here', () async {
    final change = await web.wait(
      waitingCall('update_note', {'id': f.plain, 'pinned': true}),
    );
    final keys = web.identity;
    web.identity = null;
    await catchUp();
    expect(web.claims, 0);
    expect(f.notes.isPinned(f.plain), isFalse);

    web.identity = keys;
    await service.applyWaiting();
    expect(f.notes.isPinned(f.plain), isTrue);
    expect(web.taken, [change]);
  });

  test('one it can\'t open, or that names another change, shows as one it '
      'couldn\'t make', () async {
    final stranger = await X25519().newKeyPair();
    final sealed = await sealToPublicKey(
      Uint8List.fromList(
        utf8.encode(
          jsonEncode({
            'id': 'w1',
            ...waitingCall('update_note', {'id': f.plain, 'pinned': true}),
          }),
        ),
      ),
      Uint8List.fromList((await stranger.extractPublicKey()).bytes),
    );
    web.waiting.add(McpWaitingChange(id: 'w1', sealed: sealed));
    final swapped = await web.wait({
      'id': 'elsewhere',
      ...waitingCall('update_note', {'id': f.plain, 'archived': true}),
    });
    // The helper puts its own id first; this one names another change.
    expect(swapped, 'w2');

    await catchUp();
    expect(f.notes.isPinned(f.plain), isFalse);
    expect(f.notes.byId(f.plain)!.isArchived, isFalse);
    expect(web.taken, ['w1', 'w2']);
    expect(service.activity, hasLength(2));
    for (final entry in service.activity) {
      expect(entry.refused, isTrue);
      expect(entry.app, 'An assistant');
      expect(entry.text, 'Couldn’t make a change it asked for');
    }
  });

  test('a connection lowered to Read only can\'t make it, and one removed '
      'since makes nothing', () async {
    web.grants_ = [webGrant('g1', level: 'read')];
    await web.wait(waitingCall('update_note', {'id': f.plain, 'pinned': true}));
    await web.wait(
      waitingCall('update_note', {
        'id': f.plain,
        'archived': true,
      }, grant: 'gone'),
    );
    await catchUp();
    expect(f.notes.isPinned(f.plain), isFalse);
    expect(f.notes.byId(f.plain)!.isArchived, isFalse);
    expect(web.taken, ['w1', 'w2']);
    final entry = service.activity.single;
    expect(entry.refused, isTrue);
    expect(entry.text, startsWith('Couldn’t'));
    expect(entry.text, endsWith('it can only read'));
  });

  test('a stale edit isn\'t made, and says so', () async {
    await web.wait(
      waitingCall('edit_note', {
        'id': f.plain,
        'edits': [
          {'find': 'flights = 999', 'replacement': 'flights = 500'},
        ],
      }),
    );
    final before = f.notes.byId(f.plain)!.body;
    await catchUp();
    expect(f.notes.byId(f.plain)!.body, before);
    expect(web.taken, ['w1']);
    expect(service.activity.single.refused, isTrue);
  });

  test('one the server no longer holds for this device, or can\'t be told '
      'about, is not made here', () async {
    final lost = await web.wait(
      waitingCall('append_to_note', {'id': f.plain, 'text': 'theirs'}),
    );
    web.lost.add(lost);
    await catchUp();
    expect(f.notes.byId(f.plain)!.body, isNot(contains('theirs')));
    expect(service.activity, isEmpty);

    web.lost.clear();
    web.takeFails = true;
    await service.applyWaiting();
    expect(f.notes.byId(f.plain)!.body, isNot(contains('theirs')));
    expect(web.waiting, hasLength(1));
  });

  test(
    'a change one device couldn\'t take is made once, by the next',
    () async {
      await web.wait(
        waitingCall('append_to_note', {'id': f.plain, 'text': 'once'}),
      );
      web.takeFails = true;
      await catchUp();
      web.takeFails = false;
      final laptop = McpService(
        store: McpTestStore(),
        secrets: MemorySecrets(),
        library: f.library,
        web: () => web,
        appVersion: () async => '1.35.32',
        scratch: () async => scratch,
        caughtUpAt: () => DateTime.now(),
      );
      addTearDown(laptop.dispose);
      await laptop.load();
      await laptop.applyWaiting();
      await service.applyWaiting();
      expect('once'.allMatches(f.notes.byId(f.plain)!.body), hasLength(1));
    },
  );

  test(
    'nothing is made until a pass since opening has caught this device up',
    () async {
      await web.wait(
        waitingCall('update_note', {'id': f.plain, 'pinned': true}),
      );
      service.accountChanged();
      await pumpEventQueue();
      expect(web.claims, 0, reason: 'the last pass was before this launch');

      await catchUp();
      expect(f.notes.isPinned(f.plain), isTrue);

      await web.wait(
        waitingCall('update_note', {'id': f.plain, 'archived': true}),
      );
      final claims = web.claims;
      service.setForeground(false);
      service.setForeground(true);
      await pumpEventQueue();
      expect(
        web.claims,
        claims,
        reason: 'the last pass was before coming back',
      );
      expect(f.notes.byId(f.plain)!.isArchived, isFalse);

      await catchUp();
      expect(f.notes.byId(f.plain)!.isArchived, isTrue);
    },
  );

  test('off the screen, a phone makes nothing', () async {
    await web.wait(waitingCall('update_note', {'id': f.plain, 'pinned': true}));
    await catchUp();
    await web.wait(
      waitingCall('update_note', {'id': f.plain, 'archived': true}),
    );
    service.setForeground(false);
    await service.applyWaiting();
    expect(f.notes.byId(f.plain)!.isArchived, isFalse);
    expect(web.waiting, hasLength(1));
  });

  test('one that waited 30 days unmade says so in Recent changes', () async {
    web.waiting.add(
      McpWaitingChange.expired(
        id: 'w1',
        client: 'ChatGPT',
        askedAt: DateTime(2026, 11, 10, 9),
      ),
    );
    await catchUp();
    expect(web.taken, ['w1']);
    final entry = service.activity.single;
    expect(entry.app, 'ChatGPT');
    expect(
      entry.text,
      'Couldn’t make a change from 10 Nov: it waited too long',
    );
    expect(entry.refused, isTrue);
    expect(service.canUndo(entry), isFalse);
  });

  test(
    'a change taken just as a live call used the last slot still shows',
    () async {
      await web.wait(
        waitingCall('append_to_note', {'id': f.plain, 'text': 'late'}),
      );
      web.beforeTake = () async {
        for (var i = 0; i < 30; i++) {
          web.socket.receive({
            't': 'call',
            'id': 'live$i',
            'grant': 'g1',
            'client': 'ChatGPT',
            'host': 'chatgpt.com',
            'level': 'change',
            'name': 'append_to_note',
            'args': {'id': f.plain, 'text': 'live'},
          });
        }
        await pumpEventQueue();
      };
      await service.setWebEnabled(true);
      web.socket.receive({'t': 'ready'});
      await catchUp();
      await service.applyWaiting();
      expect(f.notes.byId(f.plain)!.body, isNot(contains('late')));
      expect(web.taken, hasLength(1));
      expect(
        service.activity.first.text,
        'Couldn’t make a change it asked for',
      );
      expect(service.activity.first.refused, isTrue);
    },
  );

  test('past the limit on changes a minute, the rest wait', () async {
    for (var i = 0; i < 35; i++) {
      await web.wait(
        waitingCall('append_to_note', {'id': f.plain, 'text': 'line $i'}),
      );
    }
    await catchUp();
    expect(web.taken, hasLength(30));
    expect(web.waiting, hasLength(5));
    expect(f.notes.byId(f.plain)!.body, isNot(contains('line 30')));
  });

  test('a call that isn\'t a change, or a promised id on anything but a new '
      'note, is not made', () async {
    await web.wait(waitingCall('read_note', {'id': f.plain}));
    await web.wait(
      waitingCall('update_note', {
        'id': f.plain,
        'pinned': true,
      }, note: promised),
    );
    await web.wait(waitingCall('create_note', {'title': 'Bad id'}, note: 'x'));
    await catchUp();
    expect(f.notes.isPinned(f.plain), isFalse);
    expect(f.notes.notes.where((n) => n.body.startsWith('Bad id')), isEmpty);
    expect(web.taken, hasLength(3));
    expect(service.activity, hasLength(3));
    expect(service.activity.every((entry) => entry.refused), isTrue);
  });

  test('a phone looks again each time it comes back, and keeps the relay only '
      'on screen', () async {
    await catchUp();
    final before = web.claims;
    web.grants_ = [webGrant('g1')];
    await service.setWebEnabled(true);
    web.socket.receive({'t': 'ready'});
    await pumpEventQueue();
    expect(service.webConnected, isTrue);

    service.setForeground(false);
    await pumpEventQueue();
    expect(web.socket.closed, isTrue);
    expect(web.socket.sent, isNot(contains({'t': 'off'})));

    service.setForeground(true);
    syncedAt = DateTime.now();
    service.accountChanged();
    await pumpEventQueue();
    expect(web.claims, before + 1);
    expect(web.socket.connected, isTrue);
  });

  test('turning assistants on the web off here tells the server', () async {
    await service.setWebEnabled(true);
    web.socket.receive({'t': 'ready'});
    await pumpEventQueue();
    await service.setWebEnabled(false);
    await pumpEventQueue();
    expect(web.socket.sent.last, {'t': 'off'});
    expect(web.socket.closed, isTrue);
  });

  group('the server\'s side', () {
    HttpMcpWebApi api(MockClient client) => HttpMcpWebApi(
      baseUrl: Uri.parse('https://example.test/'),
      token: () async => 't',
      deviceId: 'd1',
      keyGeneration: () => 1,
      client: client,
    );

    test(
      'a server from before waiting changes has none, and done is quiet',
      () async {
        final paths = <String>[];
        final old = api(
          MockClient((request) async {
            paths.add('${request.method} ${request.url.path}');
            return http.Response('not found', 404);
          }),
        );
        expect(await old.claimWaiting(), isEmpty);
        expect(await old.takeWaiting(['w1']), isEmpty);
        expect(await old.takeWaiting([]), isEmpty);
        expect(paths, ['POST /mcp/waiting/claim', 'POST /mcp/waiting/take']);
        expect(old.canOpenWaiting, isFalse);
      },
    );

    test('claim reads the changes, skipping any it can\'t read; take sends '
        'the ids and makes only those it asked for', () async {
      final sealed = await sealToPublicKey(
        Uint8List.fromList([1, 2, 3]),
        web.identity!.public,
      );
      String? sent;
      final server = api(
        MockClient((request) async {
          if (request.url.path.endsWith('claim')) {
            return http.Response(
              jsonEncode({
                'changes': [
                  {
                    'id': 'w1',
                    'sealed': sealed.toJson(),
                    'created_at': '2026-12-13T08:00:00.000Z',
                  },
                  {
                    'id': 'w2',
                    'sealed': {'wrapped': 'nope'},
                  },
                  {
                    'id': 'w3',
                    'sealed': null,
                    'created_at': '2026-11-10T08:00:00.000Z',
                    'expired': {'client': null, 'host': 'example.org'},
                  },
                  {'id': 'w4', 'sealed': null, 'created_at': 'x'},
                ],
              }),
              200,
            );
          }
          sent = request.body;
          return http.Response(
            jsonEncode({
              'ids': ['w1', 'not-asked'],
            }),
            200,
          );
        }),
      );
      final changes = await server.claimWaiting();
      expect(changes.map((change) => change.id), ['w1', 'w3']);
      expect(changes.last.sealed, isNull);
      expect(changes.last.expiredClient, 'An app at example.org');
      expect(changes.last.askedAt, DateTime.utc(2026, 11, 10, 8).toLocal());
      expect(await server.takeWaiting(['w1']), ['w1']);
      expect(jsonDecode(sent!), {
        'ids': ['w1'],
      });
    });

    test('a signed-out session is still an error', () async {
      final out = api(MockClient((_) async => http.Response('', 401)));
      expect(out.claimWaiting(), throwsA(anything));
    });
  });
}
