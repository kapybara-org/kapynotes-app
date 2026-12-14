import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fake_async/fake_async.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/mcp/mcp_service.dart';
import 'package:kapy_notes/mcp/mcp_tools.dart';
import 'package:kapy_notes/sync/aead.dart';
import 'package:kapy_notes/sync/key_wrap.dart';
import 'package:kapy_notes/sync/mcp_web_api.dart';
import 'package:kapy_notes/sync/sealed_box.dart';

import 'mcp_test_helpers.dart';

/// Reading at any time: the folders a person lets one assistant on the web
/// read while no device of theirs is open, copied, sealed and kept current
/// by their devices.
void main() {
  late McpFixture f;
  late McpService service;
  late FakeWebApi web;
  DateTime? syncedAt;
  var signedIn = true;
  late String work;
  late String clients;
  late String journal;
  late String memo;
  late String diary;

  setUp(() async {
    f = McpFixture();
    work = f.folders.create('Work')!.id;
    clients = f.folders.create('Clients', parentId: work)!.id;
    journal = f.folders.create('Journal')!.id;
    memo = f.notes
        .create(body: 'Client memo\nQuarterly numbers', authored: false)
        .id;
    diary = f.notes.create(body: 'Diary\nDear diary', authored: false).id;
    expect(f.folders.file([f.plain], work), isNull);
    expect(f.folders.file([memo], clients), isNull);
    expect(f.folders.file([diary], journal), isNull);
    for (final never in [f.hidden, f.shared, f.drawing, f.archived]) {
      expect(f.folders.file([never], work), isNull, reason: never);
    }
    final tag = f.tags.create('travel')!;
    f.tags.addTag(f.plain, tag.id);

    web = FakeWebApi()
      ..grants_ = [webGrant('g1', level: 'read')]
      ..readsOffered = true;
    await web.unlock();
    syncedAt = DateTime.now().add(const Duration(minutes: 1));
    final temp = await Directory.systemTemp.createTemp('mcp-read');
    addTearDown(() => temp.delete(recursive: true));
    signedIn = true;
    service = McpService(
      store: f.store,
      secrets: MemorySecrets(),
      library: f.library,
      web: () => signedIn ? web : null,
      appVersion: () async => '1.35.40',
      scratch: () async => Directory('${temp.path}/kapy-mcpb'),
      caughtUpAt: () => syncedAt,
    );
    await service.load();
    await service.setWebEnabled(true);
    web.socket.receive({'t': 'ready'});
    await pumpEventQueue();
  });
  tearDown(() => service.dispose());

  /// What the assistant's token [keys] opens: the copy key, then the copy.
  Future<Map<String, Object?>?> openAs(
    ({Uint8List private, Uint8List public}) keys,
    String token,
  ) async {
    final sealed = web.tokens['g1']![token]!.sealed;
    if (sealed == null) return null;
    final key = await openSealedToPublicKey(
      SealedToPublicKey.fromJson(sealed)!,
      keys.private,
      keys.public,
    );
    final copy = await openBytes(
      SealedBox.fromJson(web.reads['g1']!['copy'])!,
      key!,
    );
    return jsonDecode(utf8.decode(copy!)) as Map<String, Object?>;
  }

  List<String> idsIn(Map<String, Object?> copy) => [
    for (final note in copy['notes']! as List<Object?>)
      ((note! as Map)['summary'] as Map)['id'] as String,
  ];

  test('allowing folders seals a copy of just their notes, which only the '
      'assistant\'s token opens', () async {
    final access = await web.issue('g1', 'a1');
    final refresh = await web.issue('g1', 'r1');
    expect(service.readAnytimeOffered(service.webGrants.single), isTrue);

    expect(await service.allowReadAnytime('g1', {work}), McpReadWrite.done);
    await service.keepCopies();
    expect(web.readLog, ['PUT g1', 'POST g1/keys']);
    expect(service.readAnytimeFolders('g1'), {work});

    final copy = (await openAs(access, 'a1'))!;
    expect(await openAs(refresh, 'r1'), copy);
    expect(idsIn(copy), unorderedEquals([f.plain, memo]));
    for (final never in [diary, f.hidden, f.shared, f.drawing, f.archived]) {
      expect(idsIn(copy), isNot(contains(never)));
    }
    expect(copy['folders'], [
      {
        'id': work,
        'name': 'Work',
        'parent_id': null,
        'notes': [f.plain],
      },
      {
        'id': clients,
        'name': 'Clients',
        'parent_id': work,
        'notes': [memo],
      },
    ]);
    expect(copy['tags'], [
      {'name': 'travel', 'colour': f.tags.tags.single.colour.v, 'notes': 1},
    ]);

    final listed =
        McpTools.response(
              await McpTools(
                f.library,
              ).call('list_notes', {'folder_id': work}, level: McpLevel.read),
            )['structuredContent']!
            as Map;
    final ids = [
      for (final note in listed['notes']! as List) (note as Map)['id'],
    ];
    expect(ids, containsAll([f.shared, f.drawing]));
    expect(idsIn(copy), [
      for (final id in ids)
        if (id != f.shared && id != f.drawing) id,
    ]);
    expect(
      [for (final note in copy['notes']! as List) (note as Map)['summary']],
      [
        for (final note in listed['notes']! as List)
          if ((note as Map)['id'] != f.shared && note['id'] != f.drawing) note,
      ],
    );
    final first =
        (copy['notes']! as List).firstWhere(
              (note) => ((note as Map)['summary'] as Map)['id'] == f.plain,
            )
            as Map;
    expect(first['body'], f.library.bodyOf(f.notes.byId(f.plain)!));
    expect(first['results'], contains(equals({'line': 2, 'value': '420'})));
    expect(first['search'], contains('trip budget'));
    expect((first['tasks']! as List).map((task) => (task as Map)['text']), [
      'Book taxi',
      'Pack bag',
    ]);

    final stored = jsonEncode(web.reads);
    expect(stored, isNot(contains('Trip budget')));
    expect(stored, isNot(contains('Quarterly')));
  });

  test('the copy is kept current once this device has caught up, and only '
      'when a chosen folder\'s notes change', () async {
    await service.allowReadAnytime('g1', {work});
    await service.keepCopies();
    web.readLog.clear();

    f.notes.updateBody(diary, 'Diary\nDear diary, again');
    await service.keepCopies();
    expect(web.readLog, isEmpty);

    syncedAt = null;
    f.notes.updateBody(memo, 'Client memo\nNew numbers');
    await service.keepCopies();
    expect(web.readLog, isEmpty);

    syncedAt = DateTime.now().add(const Duration(minutes: 1));
    await service.keepCopies();
    expect(web.readLog, ['PATCH g1']);
    final access = await web.issue('g1', 'a2');
    await service.refreshWebGrants();
    await service.keepCopies();
    final copy = (await openAs(access, 'a2'))!;
    final body = [
      for (final note in copy['notes']! as List)
        if (((note as Map)['summary'] as Map)['id'] == memo) note['body'],
    ];
    expect(body, ['Client memo\nNew numbers']);
  });

  test('choosing other folders keeps the key and changes the copy', () async {
    final access = await web.issue('g1', 'a1');
    await service.allowReadAnytime('g1', {work});
    await service.keepCopies();
    final keyId = web.reads['g1']!['key_id'];
    expect(await service.allowReadAnytime('g1', {journal}), McpReadWrite.done);
    await service.keepCopies();
    expect(web.reads['g1']!['key_id'], keyId);
    expect(idsIn((await openAs(access, 'a1'))!), [diary]);
    expect(service.readAnytimeFolders('g1'), {journal});
  });

  test(
    'another device\'s new key: this one opens it and writes under it',
    () async {
      await service.allowReadAnytime('g1', {work});
      await service.keepCopies();
      final key = randomKey();
      web.reads['g1'] = {
        'key_id': 'other-device-key',
        'key': (await sealToPublicKey(key, web.identity!.public)).toJson(),
        'choice': (await sealBytes(
          Uint8List.fromList(
            utf8.encode(
              jsonEncode({
                'v': 1,
                'folders': [journal],
              }),
            ),
          ),
          key,
        )).toJson(),
        'copy': (await sealBytes(Uint8List(0), key)).toJson(),
      };
      await service.refreshWebGrants();
      await service.keepCopies();
      expect(service.readAnytimeFolders('g1'), {journal});
      final copy = await openBytes(
        SealedBox.fromJson(web.reads['g1']!['copy'])!,
        key,
      );
      expect(idsIn(jsonDecode(utf8.decode(copy!)) as Map<String, Object?>), [
        diary,
      ]);
    },
  );

  test('stopping deletes the copy and forgets the key here', () async {
    final access = await web.issue('g1', 'a1');
    await service.allowReadAnytime('g1', {work});
    await service.keepCopies();
    await service.stopReadAnytime('g1');
    expect(web.readLog.last, 'DELETE g1');
    expect(web.reads, isEmpty);
    expect(await openAs(access, 'a1'), isNull);
    expect(service.readAnytimeFolders('g1'), isNull);
    expect(service.webGrants.single.readAnytime, isNull);
  });

  test('a note hidden on a device with assistants on the web off leaves '
      'the copy', () async {
    final access = await web.issue('g1', 'a1');
    await service.allowReadAnytime('g1', {work});
    await service.keepCopies();
    expect(idsIn((await openAs(access, 'a1'))!), contains(f.plain));

    // The person's phone, signed in, with the switch off here.
    final phone = McpService(
      store: McpTestStore(),
      secrets: MemorySecrets(),
      library: f.library,
      web: () => web,
      appVersion: () async => '1.35.40',
      scratch: () async =>
          Directory('${Directory.systemTemp.path}/k75-phone-mcpb'),
      caughtUpAt: () => syncedAt,
    );
    addTearDown(phone.dispose);
    await phone.load();
    await service.setWebEnabled(false);
    f.notes.hide(f.plain);
    await pumpEventQueue();
    await phone.keepCopies();
    await service.keepCopies();
    expect(idsIn((await openAs(access, 'a1'))!), isNot(contains(f.plain)));
  });

  test('with assistants on the web off here it still keeps the copies '
      'current; signing out forgets every key', () async {
    final access = await web.issue('g1', 'a1');
    await service.allowReadAnytime('g1', {work});
    await service.keepCopies();
    await service.setWebEnabled(false);
    expect(service.readAnytimeFolders('g1'), {work});
    expect(f.folders.file([memo], null), isNull);
    await pumpEventQueue();
    await service.keepCopies();
    expect(idsIn((await openAs(access, 'a1'))!), [f.plain]);

    signedIn = false;
    service.accountChanged();
    expect(service.readAnytimeFolders('g1'), isNull);
  });

  test('with assistants on the web off here, a change reaches the copy once '
      'the notes settle, or at once on leaving the screen', () async {
    final access = await web.issue('g1', 'a1');
    await service.allowReadAnytime('g1', {work});
    await service.keepCopies();
    await service.setWebEnabled(false);
    web.readLog.clear();

    fakeAsync((async) {
      f.notes.hide(f.plain);
      async.elapse(McpService.copyAfter - const Duration(seconds: 1));
      expect(web.readLog, isEmpty);
      async.elapse(const Duration(seconds: 2));
      expect(web.readLog, contains('PATCH g1'));

      web.readLog.clear();
      f.notes.updateBody(memo, 'Client memo\nNew numbers');
      async.flushMicrotasks();
      expect(web.readLog, isEmpty);
      service.setForeground(false);
      async.elapse(Duration.zero);
      expect(web.readLog, contains('PATCH g1'));
    });
    final copy = (await openAs(access, 'a1'))!;
    expect(idsIn(copy), [memo]);
    expect(jsonEncode(copy), contains('New numbers'));
  });

  test('whether any connection reads at any time is known on every '
      'signed-in device, the switch on or off', () async {
    expect(service.readsAnytime, isFalse);
    await service.allowReadAnytime('g1', {work});
    expect(service.readsAnytime, isTrue);

    final keys = web.identity;
    web.identity = null;
    final phone = McpService(
      store: McpTestStore(),
      secrets: MemorySecrets(),
      library: f.library,
      web: () => web,
      appVersion: () async => '1.35.40',
      scratch: () async =>
          Directory('${Directory.systemTemp.path}/reads-phone-mcpb'),
      caughtUpAt: () => syncedAt,
    );
    addTearDown(phone.dispose);
    await phone.load();
    await phone.keepCopies();
    expect(phone.readsAnytime, isTrue, reason: 'even before its key opens');
    web.identity = keys;

    web.copyTooBig = true;
    f.notes.updateBody(f.plain, 'Trip budget\nflights = 500');
    await service.keepCopies();
    expect(service.readsAnytime, isFalse);
    await phone.keepCopies();
    expect(phone.readsAnytime, isFalse);

    web.copyTooBig = false;
    await service.allowReadAnytime('g1', {work});
    await phone.keepCopies();
    expect(phone.readsAnytime, isTrue);
    await service.stopReadAnytime('g1');
    expect(service.readsAnytime, isFalse);
    await phone.keepCopies();
    expect(phone.readsAnytime, isFalse);

    await service.allowReadAnytime('g1', {work});
    signedIn = false;
    service.accountChanged();
    expect(service.readsAnytime, isFalse);
  });

  test('allowing again after another device replaced or deleted the copy '
      'writes it under a new key', () async {
    await service.allowReadAnytime('g1', {work});
    await service.keepCopies();
    final first = web.reads['g1']!['key_id'];

    web.reads['g1']!['key_id'] = 'another-devices-key';
    web.readLog.clear();
    expect(await service.allowReadAnytime('g1', {journal}), McpReadWrite.done);
    expect(web.readLog, ['PATCH g1', 'PUT g1']);
    final second = web.reads['g1']!['key_id'];
    expect(second, isNot(anyOf(first, 'another-devices-key')));
    expect(service.readAnytimeFolders('g1'), {journal});

    await web.deleteReadCopy('g1');
    web.readLog.clear();
    expect(await service.allowReadAnytime('g1', {work}), McpReadWrite.done);
    expect(web.readLog, ['PATCH g1', 'PUT g1']);
    expect(web.reads['g1']!['key_id'], isNot(second));
    expect(service.readAnytimeFolders('g1'), {work});
  });

  test('a server from before offers nothing, and nothing is written', () async {
    web.readsOffered = false;
    await service.refreshWebGrants();
    await service.keepCopies();
    expect(service.readAnytimeOffered(service.webGrants.single), isFalse);
    f.notes.updateBody(f.plain, 'Trip budget\nflights = 500');
    await service.keepCopies();
    expect(web.readLog, isEmpty);
  });

  test('locked or too big, it says so and keeps nothing', () async {
    final keys = web.identity;
    web.identity = null;
    expect(
      () => service.allowReadAnytime('g1', {work}),
      throwsA(isA<StateError>()),
    );
    expect(web.reads, isEmpty);
    web.identity = keys;
    web.copyTooBig = true;
    expect(await service.allowReadAnytime('g1', {work}), McpReadWrite.tooBig);
    expect(web.reads, isEmpty);

    web.copyTooBig = false;
    await service.allowReadAnytime('g1', {work});
    await service.keepCopies();
    web.copyTooBig = true;
    f.notes.updateBody(f.plain, 'Trip budget\nflights = 500');
    await service.keepCopies();
    expect(service.readAnytimeTooBig('g1'), isTrue);
    expect(web.reads, isEmpty);
    expect(service.readAnytimeFolders('g1'), isNull);

    web.copyTooBig = false;
    web.readLog.clear();
    f.notes.updateBody(f.plain, 'Trip budget\nflights = 450');
    await service.keepCopies();
    expect(web.readLog, isEmpty);
    expect(service.readAnytimeTooBig('g1'), isTrue);
    expect(await service.allowReadAnytime('g1', {clients}), McpReadWrite.done);
    expect(service.readAnytimeTooBig('g1'), isFalse);
  });

  test('the folders to choose from, each after its parent', () {
    expect(service.readAnytimeChoices, [
      (id: journal, name: 'Journal', depth: 0, parentId: null),
      (id: work, name: 'Work', depth: 0, parentId: null),
      (id: clients, name: 'Clients', depth: 1, parentId: work),
    ]);
  });
}
