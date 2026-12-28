import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/appearance.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/data/note_attachment.dart';
import 'package:kapy_notes/data/note_days.dart';
import 'package:kapy_notes/mcp/mcp_clients.dart';
import 'package:kapy_notes/mcp/mcp_library.dart';
import 'package:kapy_notes/mcp/mcp_server.dart';
import 'package:kapy_notes/mcp/mcp_service.dart';
import 'package:kapy_notes/mcp/mcp_tools.dart';

import 'mcp_test_helpers.dart';

class _Drawn implements McpMedia {
  @override
  Future<String?> fileText(NoteFileRef file) async => null;

  @override
  Future<Uint8List?> picture(NoteImageRef image) async => null;

  @override
  Future<Uint8List?> drawing(Note note) async =>
      Uint8List.fromList([0x89, 0x50, 0x4E, 0x47]);
}

/// A scripted assistant on a real socket to 127.0.0.1: it lists the tools,
/// then calls every one of them the way an assistant would, as an app that
/// may change notes and as one that may only read.
void main() {
  late McpFixture f;
  late McpService service;
  late String token;
  late Directory scratch;
  final client = HttpClient();
  tearDownAll(() => client.close(force: true));

  setUp(() async {
    f = McpFixture();
    await f.tags.load();
    await f.folders.load();
    final temp = await Directory.systemTemp.createTemp('mcp-run');
    addTearDown(() => temp.delete(recursive: true));
    scratch = Directory('${temp.path}/kapy-mcpb');
    service = McpService(
      store: f.store,
      secrets: MemorySecrets(),
      library: McpLibrary(
        notes: f.notes,
        engine: () => f.engine,
        tags: f.tags,
        folders: f.folders,
        days: NoteDayStore(McpTestStore()),
        media: _Drawn(),
        settings: f.settings,
        canEditShared: (_) => false,
        hiddenReady: () async => true,
        taskEntry: f.book.entryAt,
        saveTaskEntry: f.book.save,
      ),
      scratch: () async => scratch,
    );
    await service.load();
    await service.setEnabled(true);
    token = await service.connect(McpClientKind.claudeCode);
  });
  tearDown(() => service.dispose());

  var id = 0;
  Future<(int, Map<String, Object?>?)> rpc(
    String method, [
    Map<String, Object?> params = const {},
  ]) async {
    final request = await client.postUrl(Uri.parse(service.url!));
    request.headers
      ..set('authorization', 'Bearer $token')
      ..contentType = ContentType.json;
    request.add(
      utf8.encode(
        jsonEncode({
          'jsonrpc': '2.0',
          'id': ++id,
          'method': method,
          'params': params,
        }),
      ),
    );
    final response = await request.close();
    final text = await utf8.decodeStream(response);
    return (
      response.statusCode,
      text.isEmpty ? null : jsonDecode(text) as Map<String, Object?>,
    );
  }

  Future<Map<String, Object?>> tool(
    String name,
    Map<String, Object?> args,
  ) async {
    final (status, body) = await rpc('tools/call', {
      'name': name,
      'arguments': args,
    });
    expect(status, 200, reason: name);
    final result = body!['result']! as Map<String, Object?>;
    expect(
      result['isError'],
      isNull,
      reason: '$name: ${jsonEncode(result['content'])}',
    );
    return result['structuredContent']! as Map<String, Object?>;
  }

  test(
    'every tool answers over the endpoint, with Undo for each change',
    () async {
      final (_, listed) = await rpc('tools/list');
      final names = {
        for (final each in (listed!['result']! as Map)['tools'] as List)
          (each as Map)['name'],
      };
      expect(names, {for (final each in McpTools.all) each['name']});

      final called = <String>{};
      Future<Map<String, Object?>> run(
        String name,
        Map<String, Object?> args,
      ) async {
        called.add(name);
        final output = await tool(name, args);
        if (McpTools.writeTools.contains(name) && name != 'hide_note') {
          expect(service.canUndo(service.activity.first), isTrue, reason: name);
        }
        return output;
      }

      String idOf(Map<String, Object?> output, [String key = 'note']) =>
          (output[key]! as Map)['id']! as String;

      await run('list_notes', {'query': 'taxi'});
      await run('read_note', {'id': f.plain});
      await run('list_tasks', {'status': 'all'});
      await run('list_tags', {});
      await run('list_folders', {});
      await run('read_settings', {});
      await run('set_setting', {'setting': 'theme', 'value': 'Dusk'});
      expect(f.prefs.theme, AppTheme.dusk);
      final made = idOf(
        await run('create_note', {
          'title': 'Groceries',
          'body': '☐ Milk',
          'tags': ['Food'],
          'create_missing_tags': true,
        }),
      );
      await run('append_to_note', {'id': made, 'text': 'Bread'});
      await run('edit_note', {
        'id': made,
        'edits': [
          {'find': 'Bread', 'replacement': 'Rye bread'},
        ],
      });
      await run('update_note', {
        'id': made,
        'title': 'Shopping',
        'pinned': true,
      });
      await run('tag_note', {
        'id': made,
        'add': ['Weekly'],
        'create_missing': true,
      });
      await run('manage_tag', {
        'action': 'recolour',
        'tag': 'Weekly',
        'colour': 'rose',
      });
      final folder =
          ((await run('manage_folder', {
                    'action': 'create',
                    'name': 'Home',
                  }))['folder']!
                  as Map)['id']!
              as String;
      await run('file_note', {'note_id': made, 'folder_id': folder});
      final task = idOf(
        await run('add_task', {'note_id': made, 'text': 'Eggs'}),
        'task',
      );
      await run('set_task_due', {
        'task_id': task,
        'due': '2026-12-31',
        'time': '18:30',
        'remind': true,
      });
      await run('set_task_done', {'task_id': task, 'done': true});
      await run('edit_task', {'task_id': task, 'text': 'Six eggs'});
      await run('draw', {
        'note_id': f.drawing,
        'add': [
          {
            'kind': 'line',
            'points': [
              [0, 0],
              [40, 40],
            ],
          },
        ],
      });
      await run('read_attachment', {'note_id': f.drawing});
      await run('set_note_day', {'id': made, 'day': '2026-12-24'});
      final copy = idOf(await run('duplicate_note', {'id': made}));
      await run('delete_note', {'id': copy});
      await run('restore_note', {'id': copy});
      await run('hide_note', {'id': f.plain});

      final voice = f.notes.create(body: 'Call', authored: false).id;
      expect(
        ((await rpc('tools/call', {
              'name': 'read_voice_note',
              'arguments': {'note_id': voice, 'voice_id': 'x'},
            })).$2!['result']!
            as Map)['isError'],
        isTrue,
      );
      called.add('read_voice_note');
      expect(called, names);

      final changes = service.activity;
      expect(changes, hasLength(McpTools.writeTools.length));
      expect(changes.every((entry) => !entry.refused), isTrue);
      expect(changes.first.text, 'Moved “Trip budget” to Hidden Notes');
      expect(service.canUndo(changes.first), isFalse);
      final restored = changes[1];
      expect(restored.text, 'Restored “Shopping”');
      service.undo(restored);
      expect(
        f.notes.notes.where((note) => note.title == 'Shopping'),
        hasLength(1),
      );
      expect(
        jsonEncode(f.store.data['mcp.activity.v1']),
        isNot(contains('Milk')),
      );
      expect(f.notes.dirtyNotes.map((note) => note.id), contains(made));
    },
  );

  test(
    'a read-only app sees and runs read tools, and changes nothing',
    () async {
      service.setLevel(McpClientKind.claudeCode, McpLevel.read);
      final (_, listed) = await rpc('tools/list');
      final names = {
        for (final each in (listed!['result']! as Map)['tools'] as List)
          (each as Map)['name'],
      };
      expect(names, isNot(contains('delete_note')));
      final (_, body) = await rpc('tools/call', {
        'name': 'delete_note',
        'arguments': {'id': f.plain},
      });
      expect(((body!['result']! as Map)['isError']), isTrue);
      expect(f.notes.byId(f.plain)!.isTrashed, isFalse);
      expect(service.activity.single.refused, isTrue);
    },
  );

  test('an app may delete or hide only so many notes a minute', () async {
    final ids = [
      for (var i = 0; i <= McpServer.removalsPerMinute; i++)
        f.notes.create(body: 'Note $i', authored: false).id,
    ];
    for (final each in ids.take(McpServer.removalsPerMinute)) {
      await tool('delete_note', {'id': each});
    }
    final (status, _) = await rpc('tools/call', {
      'name': 'delete_note',
      'arguments': {'id': ids.last},
    });
    expect(status, 429);
    expect(f.notes.byId(ids.last)!.isTrashed, isFalse);
  });

  test(
    'apps connected before levels keep what the old switch allowed',
    () async {
      for (final (writes, level) in [
        (false, McpLevel.read),
        (true, McpLevel.change),
      ]) {
        final secrets = MemorySecrets();
        final store = McpTestStore();
        store.put('mcp.v1', {'enabled': false, 'writes': writes});
        await secrets.write(
          'mcp.clients.v1',
          jsonEncode([
            {'kind': 'cursor', 'hash': 'h', 'created': 1},
          ]),
        );
        final old = McpService(
          store: store,
          secrets: secrets,
          library: f.library,
          scratch: () async => scratch,
        );
        await old.load();
        expect(old.connections[McpClientKind.cursor]!.level, level);
        old.dispose();
      }
    },
  );
}
