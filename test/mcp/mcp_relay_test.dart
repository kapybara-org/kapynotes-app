import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:kapy_notes/mcp/mcp_clients.dart';
import 'package:kapy_notes/mcp/mcp_relay.dart';
import 'package:kapy_notes/mcp/mcp_server.dart';
import 'package:kapy_notes/mcp/mcp_service.dart';
import 'package:kapy_notes/mcp/mcp_tools.dart';
import 'package:kapy_notes/sync/mcp_web_api.dart';

import 'mcp_test_helpers.dart';

void main() {
  late McpFixture f;
  late McpService service;
  late FakeWebApi web;
  late bool signedIn;
  late Directory scratch;

  setUp(() async {
    f = McpFixture();
    web = FakeWebApi();
    signedIn = true;
    final temp = await Directory.systemTemp.createTemp('mcp-relay');
    addTearDown(() => temp.delete(recursive: true));
    scratch = Directory('${temp.path}/kapy-mcpb');
    service = McpService(
      store: f.store,
      secrets: MemorySecrets(),
      library: f.library,
      web: () => signedIn ? web : null,
      appVersion: () async => '1.35.21',
      scratch: () async => scratch,
    );
    await service.load();
  });
  tearDown(() => service.dispose());

  Future<Map<String, Object?>> call(
    String name,
    Map<String, Object?> args, {
    String id = 'c1',
    String grant = 'g1',
    String level = 'change',
  }) async {
    web.socket.receive({
      't': 'call',
      'id': id,
      'grant': grant,
      'client': 'ChatGPT',
      'host': 'chatgpt.com',
      'level': level,
      'name': name,
      'args': args,
    });
    await pumpEventQueue();
    final answer = web.socket.sent.lastWhere(
      (frame) => frame['t'] == 'result' && frame['id'] == id,
    );
    return answer['result']! as Map<String, Object?>;
  }

  Future<void> turnOn() async {
    web.grants_ = [webGrant('g1')];
    await service.setWebEnabled(true);
    web.socket.receive({'t': 'ready'});
    await pumpEventQueue();
  }

  test('stays closed until the person turns it on, while signed in', () async {
    expect(web.socket.connected, isFalse);
    signedIn = false;
    await service.setWebEnabled(true);
    expect(web.socket.connected, isFalse);
    expect(service.webAvailable, isFalse);
    signedIn = true;
    service.accountChanged();
    expect(web.socket.connected, isTrue);
    await pumpEventQueue();
    final hello = web.socket.sent.first;
    expect(hello['t'], 'hello');
    expect(hello['v'], McpRelay.version);
    expect(hello['app'], '1.35.21');
    expect((hello['tools']! as List), hasLength(McpTools.all.length));
    expect(hello['waiting'], isTrue);
    expect(service.webConnected, isFalse);
    web.socket.receive({'t': 'ready'});
    expect(service.webConnected, isTrue);
    expect(web.socket.sent.last, {'t': 'active'});

    signedIn = false;
    service.accountChanged();
    await pumpEventQueue();
    expect(web.socket.closed, isTrue);
    expect(service.webGrants, isEmpty);
  });

  test('a call runs here, with Undo, and its answer goes back', () async {
    await turnOn();
    final result = await call('update_note', {'id': f.plain, 'archived': true});
    expect(result['isError'], isNull);
    expect(f.notes.byId(f.plain)!.isArchived, isTrue);
    final entry = service.activity.single;
    expect(entry.app, 'ChatGPT');
    expect(entry.client, McpService.webClient('g1'));
    expect(service.canUndo(entry), isTrue);
    service.undo(entry);
    expect(f.notes.byId(f.plain)!.isArchived, isFalse);
  });

  test(
    'a read-only grant changes nothing, even when the server says change',
    () async {
      await turnOn();
      final read = await call('append_to_note', {
        'id': f.plain,
        'text': 'x',
      }, level: 'read');
      expect(read['isError'], isTrue);
      web.grants_ = [webGrant('g1', level: 'read')];
      await service.refreshWebGrants();
      final stale = await call('append_to_note', {
        'id': f.plain,
        'text': 'x',
      }, id: 'c2');
      expect(stale['isError'], isTrue);
      expect(f.notes.byId(f.plain)!.body, isNot(endsWith('x')));
    },
  );

  test('Hidden notes stay sealed over the relay', () async {
    await turnOn();
    final hidden = await call('read_note', {'id': f.hidden});
    expect(hidden['isError'], isTrue);
    expect(jsonEncode(hidden), isNot(contains('Secret')));
    final listed = await call('list_notes', {
      'in': 'notes_and_archive',
    }, id: 'c2');
    expect(jsonEncode(listed), isNot(contains(f.hidden)));
  });

  test('malformed calls get an error, never a crash', () async {
    await turnOn();
    web.socket.receive({
      't': 'call',
      'id': 'bad',
      'grant': 'g1',
      'level': 'everything',
      'name': 'read_note',
      'args': {'id': f.plain},
    });
    web.socket.receive({'t': 'call', 'id': 'x' * 100});
    web.socket.receive({'t': 'surprise'});
    await pumpEventQueue();
    final bad = web.socket.sent.lastWhere((frame) => frame['id'] == 'bad');
    expect((bad['result']! as Map)['isError'], isTrue);
    expect(web.socket.sent.where((frame) => frame['id'] == 'x' * 100), isEmpty);
  });

  test('each assistant on the web has its own limit on changes', () async {
    await turnOn();
    for (var i = 0; i < McpServer.writesPerMinute; i++) {
      final result = await call('update_note', {
        'id': f.plain,
        'pinned': i.isEven,
      }, id: 'w$i');
      expect(result['isError'], isNull);
    }
    final over = await call('update_note', {
      'id': f.plain,
      'pinned': true,
    }, id: 'over');
    expect(
      ((over['content']! as List).single as Map)['text'],
      McpServer.slowDown,
    );
    web.grants_ = [webGrant('g1'), webGrant('g2')];
    final other = await call(
      'update_note',
      {'id': f.plain, 'pinned': false},
      id: 'other',
      grant: 'g2',
    );
    expect(other['isError'], isNull);
  });

  test('levels and Revoke go to the server, and the list follows', () async {
    await turnOn();
    expect(service.webGrants.single.id, 'g1');
    await service.setWebLevel('g1', McpLevel.read);
    expect(web.levels, {'g1': 'read'});
    await service.revokeWeb('g1');
    expect(web.revoked, ['g1']);
    web.grants_ = [];
    web.socket.receive({'t': 'grants'});
    await pumpEventQueue();
    expect(service.webGrants, isEmpty);
  });

  test('the hello names the installed version when none is given', () async {
    PackageInfo.setMockInitialValues(
      appName: 'Kapy Notes',
      packageName: 'com.kapybara.kapynotes',
      version: '1.35.31',
      buildNumber: '1',
      buildSignature: '',
    );
    final installed = McpService(
      store: f.store,
      secrets: MemorySecrets(),
      library: f.library,
      web: () => web,
      scratch: () async => scratch,
    );
    addTearDown(installed.dispose);
    await installed.load();
    await installed.setWebEnabled(true);
    await pumpEventQueue();
    final hello = web.socket.sent.firstWhere((frame) => frame['t'] == 'hello');
    expect(hello['app'], '1.35.31');
  });

  test(
    'a failed try says so and keeps trying until the server has it',
    () async {
      web.grants_ = [webGrant('g1')];
      await service.setWebEnabled(true);
      await pumpEventQueue();
      expect(service.webConnected, isFalse);
      expect(service.webRetrying, isFalse);

      web.socket.drop();
      expect(service.webRetrying, isTrue);
      web.socket.sent.clear();
      web.socket.connect();
      await pumpEventQueue();
      expect(web.socket.sent.single['t'], 'hello');
      expect(service.webRetrying, isTrue);

      web.socket.receive({'t': 'ready'});
      expect(service.webConnected, isTrue);
      expect(service.webRetrying, isFalse);
    },
  );

  McpService withVersion(Future<String> Function() version) {
    final made = McpService(
      store: f.store,
      secrets: MemorySecrets(),
      library: f.library,
      web: () => web,
      appVersion: version,
      scratch: () async => scratch,
    );
    addTearDown(made.dispose);
    return made;
  }

  test('a hello whose version comes after its connection went is never '
      'sent, and the next connection says hello once', () async {
    final asked = <Completer<String>>[];
    final relayed = withVersion(() {
      final version = Completer<String>();
      asked.add(version);
      return version.future;
    });
    await relayed.load();
    await relayed.setWebEnabled(true);
    await pumpEventQueue();
    expect(asked, hasLength(1));
    web.socket.drop();
    asked.first.complete('1.35.31');
    await pumpEventQueue();
    expect(web.socket.sent.where((frame) => frame['t'] == 'hello'), isEmpty);

    web.socket.connect();
    await pumpEventQueue();
    asked.last.complete('1.35.31');
    await pumpEventQueue();
    expect(
      web.socket.sent.where((frame) => frame['t'] == 'hello'),
      hasLength(1),
    );
  });

  for (final (name, version) in [
    ('a version that cannot be read', () async => throw StateError('none')),
    ('an empty version', () async => ''),
  ]) {
    test('$name says hello as unknown, never with no version', () async {
      final relayed = withVersion(version);
      await relayed.load();
      await relayed.setWebEnabled(true);
      await pumpEventQueue();
      final hello = web.socket.sent.singleWhere(
        (frame) => frame['t'] == 'hello',
      );
      expect(hello['app'], 'unknown');
    });
  }

  test('turning it off closes the relay, and the switch is kept', () async {
    await turnOn();
    await service.setWebEnabled(false);
    await pumpEventQueue();
    expect(web.socket.closed, isTrue);
    expect(service.webConnected, isFalse);
    expect((f.store.data['mcp.v1']! as Map)['web'], isFalse);
  });

  test('a local app and the web keep separate Recent changes lines', () async {
    await turnOn();
    await service.setEnabled(true);
    await service.connect(McpClientKind.codex);
    await call('update_note', {'id': f.plain, 'pinned': true});
    expect(service.activity.single.app, 'ChatGPT');
    await service.setEnabled(false);
  });
  test('an assistant the server doesn’t know is named by its host', () async {
    await turnOn();
    final grant = McpWebGrant.fromJson({
      'id': 'g9',
      'client': null,
      'host': 'notes.example.com',
      'level': 'change',
      'created_at': '2026-12-05T07:00:00.000Z',
      'last_used_at': null,
    })!;
    expect(grant.client, 'An app at notes.example.com');
    expect(grant.lastUsedAt, isNull);
    web.grants_ = [webGrant('g1'), grant];

    web.socket.receive({
      't': 'call',
      'id': 'c9',
      'grant': 'g9',
      'client': null,
      'host': 'notes.example.com',
      'level': 'change',
      'name': 'update_note',
      'args': {'id': f.plain, 'pinned': true},
    });
    await pumpEventQueue();
    final answer = web.socket.sent.lastWhere(
      (frame) => frame['t'] == 'result' && frame['id'] == 'c9',
    );
    expect((answer['result']! as Map)['isError'], isNull);
    expect(service.activity.single.app, 'An app at notes.example.com');
  });

  test('a connection this app can’t find only reads', () async {
    await turnOn();
    final result = await call('update_note', {
      'id': f.plain,
      'archived': true,
    }, grant: 'g7');
    expect(result['isError'], isTrue);
    expect(f.notes.byId(f.plain)!.isArchived, isFalse);
    final read = await call('list_notes', {}, id: 'c2', grant: 'g7');
    expect(read['isError'], isNull);
  });
}
