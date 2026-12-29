import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/crdt/text_diff.dart';
import 'package:kapy_notes/data/blob_store.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/data/note_attachment.dart';
import 'package:kapy_notes/data/note_days.dart';
import 'package:kapy_notes/data/stamped.dart';
import 'package:kapy_notes/data/task_index.dart';
import 'package:kapy_notes/data/task_lines.dart';
import 'package:kapy_notes/data/task_repeat.dart';
import 'package:kapy_notes/mcp/mcp_library.dart';
import 'package:kapy_notes/mcp/mcp_tools.dart';

import 'mcp_test_helpers.dart';

class _Media implements McpMedia {
  final words = <String, String>{};
  final pictures = <String, Uint8List>{};
  Uint8List? drawn;

  @override
  Future<String?> fileText(NoteFileRef file) async => words[file.hash];

  @override
  Future<Uint8List?> picture(NoteImageRef image) async => pictures[image.hash];

  @override
  Future<Uint8List?> drawing(Note note) async => drawn;
}

void main() {
  late McpFixture f;
  late NoteDayStore days;
  late _Media media;
  late Set<String> editable;
  late bool hiddenReady;
  late McpLibrary library;
  late McpTools tools;

  setUp(() async {
    final blobs = await Directory.systemTemp.createTemp('mcp-blobs');
    addTearDown(() => blobs.delete(recursive: true));
    f = McpFixture(blobs: BlobStore(directory: blobs));
    await f.tags.load();
    await f.folders.load();
    days = NoteDayStore(McpTestStore());
    media = _Media();
    editable = {};
    hiddenReady = true;
    library = McpLibrary(
      notes: f.notes,
      engine: () => f.engine,
      tags: f.tags,
      folders: f.folders,
      days: days,
      media: media,
      canCreate: () => true,
      isLocked: (note) => f.locked.contains(note.id),
      canEditShared: (note) => editable.contains(note.id),
      sharedBy: (_) => 'Asha',
      hiddenReady: () async => hiddenReady,
      displayTime: (instant) => instant.toUtc(),
    );
    tools = McpTools(library);
  });

  Future<McpToolResult> call(
    String name,
    Map<String, Object?> args, {
    McpLevel level = McpLevel.change,
  }) => tools.call(name, args, level: level);

  Future<Map<String, Object?>> ok(
    String name,
    Map<String, Object?> args,
  ) async {
    final result = await call(name, args);
    expect(result.error, isNull, reason: '$name: ${result.error}');
    return result.output!;
  }

  Future<String> refused(String name, Map<String, Object?> args) async {
    final result = await call(name, args);
    expect(result.output, isNull, reason: name);
    return result.error!;
  }

  Future<List<String>> ids(Map<String, Object?> args) async => [
    for (final note in (await ok('list_notes', args))['notes']! as List)
      (note as Map)['id']! as String,
  ];

  group('schemas', () {
    test('every tool is described fully and closed to unknown fields', () {
      final all = McpTools.all;
      expect(all.map((tool) => tool['name']).toSet(), hasLength(all.length));
      for (final tool in all) {
        final name = tool['name'];
        expect(tool['title'], isA<String>(), reason: '$name');
        expect(
          (tool['description']! as String).length,
          greaterThan(30),
          reason: '$name',
        );
        final input = tool['inputSchema']! as Map;
        expect(input['type'], 'object', reason: '$name');
        expect(input['additionalProperties'], isFalse, reason: '$name');
        for (final key in input['required'] as List) {
          expect((input['properties']! as Map).keys, contains(key));
        }
        expect((tool['outputSchema']! as Map)['type'], 'object');
        final hints = tool['annotations']! as Map;
        expect(hints['openWorldHint'], isFalse, reason: '$name');
        if (McpTools.removingTools.contains(name)) {
          expect(hints['destructiveHint'], isTrue, reason: '$name');
        }
      }
      expect(jsonEncode(all), isNot(contains('Allow changes')));
    });

    test('a read-only app is offered only tools marked read-only', () {
      for (final tool in tools.definitions(level: McpLevel.read)) {
        expect((tool['annotations']! as Map)['readOnlyHint'], isTrue);
      }
      expect(
        tools.definitions(level: McpLevel.change),
        hasLength(McpTools.all.length),
      );
    });

    test('a summary carries every field its schema requires', () async {
      final note = (await ok('read_note', {'id': f.plain}))['note']! as Map;
      final listed = McpTools.all.first['outputSchema']! as Map;
      final items =
          ((listed['properties']! as Map)['notes']! as Map)['items']! as Map;
      expect(note.keys, containsAll(items['required']! as List));
    });
  });

  group('Recently deleted', () {
    test('delete moves a note there, never deletes it, and undoes', () async {
      final before = f.notes.byId(f.plain)!.body;
      final result = await call('delete_note', {'id': f.plain});
      expect(result.error, isNull);
      expect(f.notes.byId(f.plain)!.isTrashed, isTrue);
      expect(f.notes.byId(f.plain)!.body, before);
      expect(f.notes.dirtyNotes.map((n) => n.id), contains(f.plain));
      expect(await ids({}), isNot(contains(f.plain)));
      expect(await ids({'in': 'recently_deleted'}), [f.plain]);
      expect(await refused('read_note', {'id': f.plain}), McpLibrary.notFound);
      expect(result.activity, 'Moved “Trip budget” to Recently deleted');
      expect(result.undo!.possible(), isTrue);
      result.undo!.run();
      expect(f.notes.byId(f.plain)!.isTrashed, isFalse);
      expect(result.undo!.possible(), isFalse);
    });

    test('a note with a page says its page is off, in the same line', () async {
      final paged = McpTools(
        McpLibrary(
          notes: f.notes,
          engine: () => f.engine,
          hiddenReady: () async => true,
          pageOffLine: (note) =>
              note.id == f.plain ? 'Its page is off now.' : null,
        ),
      );
      final deleted = await paged.call('delete_note', {
        'id': f.plain,
      }, level: McpLevel.change);
      expect(
        deleted.activity,
        'Moved “Trip budget” to Recently deleted. Its page is off now.',
      );
      expect(deleted.output!['pageOff'], 'Its page is off now.');
      deleted.undo!.run();
      final hidden = await paged.call('hide_note', {
        'id': f.plain,
      }, level: McpLevel.change);
      expect(
        hidden.activity,
        'Moved “Trip budget” to Hidden Notes. Its page is off now.',
      );
    });

    test('a hide that is refused takes back that its page went', () async {
      final unsaid = <String>[];
      final paged = McpTools(
        McpLibrary(
          notes: f.notes,
          engine: () => f.engine,
          hiddenReady: () async => false,
          pageOffLine: (_) => 'Its page is off now.',
          pageOffUnsaid: (note) => unsaid.add(note.id),
        ),
      );
      final hidden = await paged.call('hide_note', {
        'id': f.plain,
      }, level: McpLevel.change);
      expect(hidden.error, isNotNull);
      expect(unsaid, [f.plain]);
    });

    test('restore puts a note back, and its undo deletes it again', () async {
      await ok('delete_note', {'id': f.plain});
      final result = await call('restore_note', {'id': f.plain});
      expect(result.error, isNull);
      expect(f.notes.byId(f.plain)!.isTrashed, isFalse);
      expect(await ids({}), contains(f.plain));
      result.undo!.run();
      expect(f.notes.byId(f.plain)!.isTrashed, isTrue);
    });

    test('shared, Hidden and unknown notes are refused', () async {
      expect(
        await refused('delete_note', {'id': f.shared}),
        'Notes in shared spaces can’t be deleted from here.',
      );
      expect(
        await refused('delete_note', {'id': f.hidden}),
        McpLibrary.notFound,
      );
      expect(
        await refused('restore_note', {'id': f.plain}),
        'No note with that id in Recently deleted.',
      );
      f.notes.trashAll([f.hidden]);
      expect(
        await refused('restore_note', {'id': f.hidden}),
        'No note with that id in Recently deleted.',
      );
      expect(await ids({'in': 'recently_deleted'}), isEmpty);
    });
  });

  group('Hidden Notes', () {
    test('a note can be hidden, after which it is gone from here', () async {
      final result = await call('hide_note', {'id': f.plain});
      expect(result.error, isNull);
      expect(result.undo, isNull);
      expect(f.notes.byId(f.plain)!.isHidden, isTrue);
      expect(await refused('read_note', {'id': f.plain}), McpLibrary.notFound);
      expect(await refused('hide_note', {'id': f.plain}), McpLibrary.notFound);
      for (final place in [
        'notes',
        'archive',
        'notes_and_archive',
        'recently_deleted',
      ]) {
        expect(await ids({'in': place}), isNot(contains(f.plain)));
      }
    });

    test('nothing is hidden before Hidden Notes is set up here', () async {
      hiddenReady = false;
      expect(
        await refused('hide_note', {'id': f.plain}),
        startsWith('Hidden Notes isn’t set up on this computer yet.'),
      );
      expect(f.notes.byId(f.plain)!.isHidden, isFalse);
    });

    test('shared and archived notes aren’t hidden', () async {
      expect(
        await refused('hide_note', {'id': f.shared}),
        'Notes in shared spaces can’t be hidden.',
      );
      expect(
        await refused('hide_note', {'id': f.archived}),
        'Archived notes can’t be hidden.',
      );
    });

    test(
      'no tool reads, finds, changes or brings back a Hidden note',
      () async {
        const lists = {
          'list_notes',
          'list_tasks',
          'list_tags',
          'list_folders',
          'manage_tag',
          'manage_folder',
          'create_note',
        };
        for (final tool in McpTools.all) {
          final name = tool['name']! as String;
          if (lists.contains(name)) continue;
          final result = await call(name, {
            'id': f.hidden,
            'note_id': f.hidden,
            'task_id': '${f.hidden}~x~0',
            'title': 'x',
            'text': 'x',
            'day': '2026-12-01',
            'pinned': true,
            'done': true,
            'voice_id': 'x',
            'edits': [
              {'find': 'x', 'replacement': 'y'},
            ],
          });
          expect(result.output, isNull, reason: name);
        }
        expect(f.notes.byId(f.hidden)!.isHidden, isTrue);
        expect(f.notes.byId(f.hidden)!.body, 'Secret diary\nnothing to see');
        final tasks =
            (await ok('list_tasks', {'status': 'all'}))['tasks']! as List;
        expect(jsonEncode(tasks), isNot(contains(f.hidden)));
      },
    );
  });

  group('days', () {
    test('a note moves to another day, is found there, and undoes', () async {
      final result = await call('set_note_day', {
        'id': f.plain,
        'day': '2026-11-03',
      });
      expect(result.error, isNull);
      expect(days.dayOf(f.plain), DateTime(2026, 11, 3));
      expect((result.output!['note']! as Map)['day'], '2026-11-03');
      expect(await ids({'from': '2026-11-01', 'to': '2026-11-05'}), [f.plain]);
      expect(result.activity, 'Moved “Trip budget” to 2026-11-03');
      result.undo!.run();
      expect(days.dayOf(f.plain), isNull);
    });

    test('null takes the day away, and a bad day is refused', () async {
      await ok('set_note_day', {'id': f.plain, 'day': '2026-11-03'});
      final cleared = await call('set_note_day', {'id': f.plain, 'day': null});
      expect(days.dayOf(f.plain), isNull);
      cleared.undo!.run();
      expect(days.dayOf(f.plain), DateTime(2026, 11, 3));
      expect(
        await refused('set_note_day', {'id': f.plain, 'day': '2026-02-30'}),
        'day is a day as YYYY-MM-DD.',
      );
      expect(
        await refused('set_note_day', {'id': f.plain}),
        'day is required.',
      );
      expect(
        await refused('set_note_day', {'id': f.archived, 'day': '2026-11-03'}),
        'Archived notes can’t be moved to another day.',
      );
    });
  });

  group('duplicate_note', () {
    test('copies words, tags and folder; its undo deletes the copy', () async {
      final trip = f.tags.create('Trip')!;
      f.tags.addTag(f.plain, trip.id);
      final folder = f.folders.create('Plans')!;
      f.folders.file([f.plain], folder.id);
      final result = await call('duplicate_note', {
        'id': f.plain,
        'title': 'Trip budget copy',
      });
      expect(result.error, isNull);
      final copy = result.output!['note']! as Map;
      final id = copy['id']! as String;
      expect(id, isNot(f.plain));
      expect(copy['title'], 'Trip budget copy');
      expect(copy['tags'], ['Trip']);
      expect(copy['folder_id'], folder.id);
      expect(
        f.notes.byId(id)!.body,
        f.notes
            .byId(f.plain)!
            .body
            .replaceFirst('Trip budget', 'Trip budget copy'),
      );
      expect(f.notes.dirtyNotes.map((n) => n.id), contains(id));
      result.undo!.run();
      expect(f.notes.byId(id)!.isTrashed, isTrue);
      expect(f.notes.byId(f.plain)!.isTrashed, isFalse);
    });

    test('a copy uploads its files again under itself', () async {
      final hash = await f.notes.blobs.put(
        Uint8List.fromList(utf8.encode('lease')),
        extension: 'pdf',
      );
      final id = f.notes.create(body: 'Docs', authored: false).id;
      const body = 'Docs\n\uFFFC';
      f.notes.updateForAssistant(
        id,
        body,
        diffTexts('Docs', body),
        attachments: [
          NoteFileRef(
            offset: 5,
            hash: hash,
            key: Uint8List(32),
            mime: 'application/pdf',
            bytes: 5,
            name: 'Lease.pdf',
            attachmentId: 'srv-1',
          ),
        ],
      );
      final copy = (await ok('duplicate_note', {'id': id}))['note']! as Map;
      final ref = f.notes.byId(copy['id']! as String)!.attachments.single;
      expect(ref.hash, hash);
      expect(ref.attachmentId, isNull);
      expect(f.notes.byId(id)!.attachments.single.attachmentId, 'srv-1');
    });

    test('a note whose files aren’t here yet isn’t copied', () async {
      final id = f.notes.create(body: 'Docs', authored: false).id;
      const body = 'Docs\n\uFFFC';
      f.notes.updateForAssistant(
        id,
        body,
        diffTexts('Docs', body),
        attachments: [
          NoteImageRef(
            offset: 5,
            hash: 'notheremissing',
            key: Uint8List(32),
            mime: 'image/png',
            width: 10,
            height: 10,
            bytes: 100,
            attachmentId: 'srv-2',
          ),
        ],
      );
      final before = f.notes.notes.length;
      final result = await call('duplicate_note', {'id': id});
      expect(result.error, contains('aren’t all on this computer'));
      expect(f.notes.notes.length, before);
    });

    test('a note with a meeting is copied with its words, though the '
        'sound stays on the computer that recorded it', () async {
      final id = f.notes.create(body: 'Sync', authored: false).id;
      const body = 'Sync\n\uFFFC';
      f.notes.updateForAssistant(
        id,
        body,
        diffTexts('Sync', body),
        attachments: [
          NoteMeetingRef(
            offset: 5,
            hash: '${NoteMeetingRef.hashPrefix}20270108T101500-a9ee088e',
            key: Uint8List(32),
            startedAt: 1799000000000,
            durationMs: 4000,
            stage: MeetingNoteStage.done,
            transcript: VoiceTranscript(
              lang: 'en',
              engine: 'on-device',
              at: 1799000100000,
              segments: const [
                TranscriptSegment(s: 0, e: 2000, t: 'Launch moves.'),
              ],
            ),
          ),
        ],
      );
      final copy = (await ok('duplicate_note', {'id': id}))['note']! as Map;
      final ref =
          f.notes.byId(copy['id']! as String)!.attachments.single
              as NoteMeetingRef;
      expect(ref.transcript!.segments.single.t, 'Launch moves.');
      expect(ref.isUploaded, isTrue);
    });

    test('a shared note is copied as the person’s own', () async {
      final copy =
          (await ok('duplicate_note', {'id': f.shared}))['note']! as Map;
      final note = f.notes.byId(copy['id']! as String)!;
      expect(note.isShared, isFalse);
      expect(note.body, 'Team plan\n☐ Ship it');
      expect(copy['can_change'], isTrue);
    });
  });

  group('shared notes', () {
    const viewOnly = 'This note is shared with the person to view only.';

    test('a note shared to view only reads, and refuses changes', () async {
      final read = await ok('read_note', {'id': f.shared});
      expect(read['body'], startsWith('Team plan'));
      expect((read['note']! as Map)['shared_by'], 'Asha');
      expect((read['note']! as Map)['can_change'], isFalse);
      expect(read['read_only'], viewOnly);
      expect(
        await refused('append_to_note', {'id': f.shared, 'text': 'x'}),
        viewOnly,
      );
      expect(f.notes.byId(f.shared)!.body, 'Team plan\n☐ Ship it');
    });

    test('a note the person may change takes changes, which undo', () async {
      editable.add(f.shared);
      final result = await call('append_to_note', {
        'id': f.shared,
        'text': 'Launch Friday',
      });
      expect(result.error, isNull);
      expect(
        f.notes.byId(f.shared)!.body,
        'Team plan\n☐ Ship it\nLaunch Friday',
      );
      result.undo!.run();
      expect(f.notes.byId(f.shared)!.body, 'Team plan\n☐ Ship it');
    });

    test('Kapy AI’s library still treats every shared note as read-only', () {
      editable.add(f.shared);
      expect(
        f.library.readOnlyReason(f.notes.byId(f.shared)!),
        'Notes in shared spaces are read-only here.',
      );
    });

    test('shared: true and false narrow the list', () async {
      expect(await ids({'shared': true}), [f.shared]);
      expect(await ids({'shared': false}), isNot(contains(f.shared)));
    });
  });

  group('search filters', () {
    test('tasks, tags, folders and kind narrow the list', () async {
      final done = f.notes
          .create(body: 'Errands\n☑ Post office', authored: false)
          .id;
      final none = f.notes.create(body: 'Ideas\nno boxes', authored: false).id;
      expect(await ids({'tasks': 'open'}), containsAll([f.plain, f.shared]));
      expect(await ids({'tasks': 'open'}), isNot(contains(done)));
      expect(await ids({'tasks': 'all_done'}), [done]);
      expect(await ids({'tasks': 'none'}), containsAll([none, f.drawing]));
      expect(await ids({'kind': 'drawing'}), [f.drawing]);

      final a = f.tags.create('A')!;
      final b = f.tags.create('B')!;
      f.tags.addTag(f.plain, a.id);
      f.tags.addTag(f.plain, b.id);
      f.tags.addTag(done, a.id);
      expect(
        await ids({
          'tags': ['A', 'B'],
        }),
        [f.plain],
      );

      final top = f.folders.create('Top')!;
      final inner = f.folders.create('Inner', parentId: top.id)!;
      f.folders.file([none], inner.id);
      expect(await ids({'folder_id': top.id}), [none]);
      expect(
        await refused('list_notes', {'folder_id': 'missing'}),
        'No notebook with that id.',
      );
      expect(
        await refused('list_notes', {'tasks': 'some'}),
        'tasks is open, all_done, any or none.',
      );
    });

    test('list_tasks says how a repeating task repeats and when it is '
        'next due; a one-off says neither', () async {
      final friday = DateTime(2026, 12, 18);
      final rule = TaskRepeat.weekly(friday);
      final repeating = McpTools(
        McpLibrary(
          notes: f.notes,
          engine: () => f.engine,
          taskEntry: repeatingTask('Book taxi', rule, friday),
        ),
      );
      final result = await repeating.call('list_tasks', {
        'status': 'all',
        'note_id': f.plain,
      }, level: McpLevel.change);
      final tasks = [
        for (final task in result.output!['tasks']! as List)
          task as Map<String, Object?>,
      ];
      final taxi = tasks.firstWhere((task) => task['text'] == 'Book taxi');
      expect(taxi['repeats'], rule.summary);
      expect(taxi['repeats'], contains('Friday'));
      expect(taxi['next'], '2026-12-18');
      final bag = tasks.firstWhere((task) => task['text'] == 'Pack bag');
      expect(bag.containsKey('repeats'), isFalse);
      expect(bag.containsKey('next'), isFalse);
    });

    test('list_tasks says the day a task is due, with its time only when '
        'it has an hour, and a repeat on a day alone says when it is next '
        'due', () async {
      final sunday = DateTime(2026, 12, 27);
      TaskEntry? entry(Note note, TaskLine line) {
        final words = note.body.substring(line.textStart, line.end).trim();
        final base = TaskEntry(
          id: '${note.id}:${line.textStart}',
          noteId: note.id,
          anchor: '1:${line.textStart}',
          words: Stamped(words, 1),
          addedAt: 1,
        );
        return switch (words) {
          'Book taxi' => base.copyWith(
            time: const Stamped(null, 2),
            day: Stamped(sunday, 2),
            repeat: Stamped(TaskRepeat.weekly(sunday), 2),
          ),
          'Pack bag' => base.copyWith(
            time: Stamped(TaskTime(sunday, 9 * 60 + 5, alert: true), 2),
          ),
          _ => base,
        };
      }

      final dated = McpTools(
        McpLibrary(notes: f.notes, engine: () => f.engine, taskEntry: entry),
      );
      final result = await dated.call('list_tasks', {
        'status': 'all',
        'note_id': f.plain,
      }, level: McpLevel.change);
      final tasks = [
        for (final task in result.output!['tasks']! as List)
          task as Map<String, Object?>,
      ];
      final taxi = tasks.firstWhere((task) => task['text'] == 'Book taxi');
      expect(taxi['due'], '2026-12-27');
      expect(taxi.containsKey('time'), isFalse);
      expect(taxi['next'], '2026-12-27');
      final bag = tasks.firstWhere((task) => task['text'] == 'Pack bag');
      expect(bag['due'], '2026-12-27');
      expect(bag['time'], '09:05');
    });

    test('ticking off a repeating task names its next date in the change '
        'card', () async {
      final friday = DateTime(2030, 1, 4);
      final repeating = McpTools(
        McpLibrary(
          notes: f.notes,
          engine: () => f.engine,
          taskEntry: repeatingTask(
            'Book taxi',
            TaskRepeat.weekly(friday),
            friday,
          ),
        ),
      );
      final tasks =
          (await repeating.call('list_tasks', {
                'note_id': f.plain,
              }, level: McpLevel.change)).output!['tasks']!
              as List;
      final taxi = (tasks.single as Map)['id']! as String;
      final result = await repeating.call('set_task_done', {
        'task_id': taxi,
        'done': true,
      }, level: McpLevel.change);
      expect(result.error, isNull);
      expect(
        result.activity,
        'Ticked off a task in “Trip budget”. Next: Fri 11 Jan',
      );
    });

    test('list_tasks narrows by the notes they are in', () async {
      final tag = f.tags.create('Work')!;
      f.tags.addTag(f.shared, tag.id);
      final tasks =
          (await ok('list_tasks', {
                'tags': ['Work'],
              }))['tasks']!
              as List;
      expect([for (final t in tasks) (t as Map)['text']], ['Ship it']);
    });
  });

  group('read_attachment', () {
    String withFiles() {
      final id = f.notes.create(body: 'Docs', authored: false).id;
      const body = 'Docs\n\uFFFC\n\uFFFC';
      f.notes.updateForAssistant(
        id,
        body,
        diffTexts('Docs', body),
        attachments: [
          NoteFileRef(
            offset: 5,
            hash: 'pdfhash',
            key: Uint8List(32),
            mime: 'application/pdf',
            bytes: 1000,
            name: 'Lease.pdf',
          ),
          NoteImageRef(
            offset: 7,
            hash: 'pichash',
            key: Uint8List(32),
            mime: 'image/png',
            width: 10,
            height: 10,
            bytes: 100,
          ),
        ],
      );
      return id;
    }

    test('reads a file’s words', () async {
      final id = withFiles();
      media.words['pdfhash'] = 'Rent is due on the first.';
      final read = await ok('read_note', {'id': id});
      expect(((read['attachments']! as List).first as Map)['index'], 0);
      final file = await ok('read_attachment', {'note_id': id, 'index': 0});
      expect(file['name'], 'Lease.pdf');
      expect(file['text'], 'Rent is due on the first.');
      expect(file['next_offset'], isNull);
    });

    test('shows a picture beside the answer', () async {
      final id = withFiles();
      media.pictures['pichash'] = Uint8List.fromList([0xFF, 0xD8, 0xFF, 1]);
      final result = await call('read_attachment', {'note_id': id, 'index': 1});
      final response = McpTools.response(result);
      final content = response['content']! as List;
      expect((content.last as Map)['type'], 'image');
      expect((content.last as Map)['mimeType'], 'image/jpeg');
      expect(
        (response['structuredContent']! as Map).containsKey('picture'),
        isFalse,
      );
    });

    test('a drawing can be seen; what can’t be read says so', () async {
      media.drawn = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47]);
      final drawing = await call('read_attachment', {'note_id': f.drawing});
      final content = McpTools.response(drawing)['content']! as List;
      expect((content.last as Map)['mimeType'], 'image/png');
      final id = withFiles();
      expect(
        await refused('read_attachment', {'note_id': id, 'index': 0}),
        'Kapy Notes can’t read the words in that file.',
      );
      expect(
        await refused('read_attachment', {'note_id': id, 'index': 9}),
        'That note has no attachment at that index.',
      );
      expect(
        await refused('read_attachment', {'note_id': f.hidden, 'index': 0}),
        McpLibrary.notFound,
      );
    });
  });

  group('undo', () {
    test('create_note, set_task_done, edit_task and draw each undo', () async {
      final created = await call('create_note', {'title': 'Groceries'});
      final id = (created.output!['note']! as Map)['id']! as String;
      created.undo!.run();
      expect(f.notes.byId(id)!.isTrashed, isTrue);

      final tasks =
          (await ok('list_tasks', {'note_id': f.plain}))['tasks']! as List;
      final taxi = (tasks.single as Map)['id'];
      final ticked = await call('set_task_done', {
        'task_id': taxi,
        'done': true,
      });
      expect(f.notes.byId(f.plain)!.body, contains('☑ Book taxi'));
      ticked.undo!.run();
      expect(f.notes.byId(f.plain)!.body, contains('☐ Book taxi'));

      final before = f.notes.byId(f.plain)!.body;
      final removed = await call('edit_task', {
        'task_id': taxi,
        'remove': true,
      });
      expect(f.notes.byId(f.plain)!.body, isNot(contains('Book taxi')));
      removed.undo!.run();
      expect(f.notes.byId(f.plain)!.body, before);

      final drawn = await call('draw', {
        'note_id': f.drawing,
        'add': [
          {
            'kind': 'rect',
            'points': [
              [0, 0],
              [10, 10],
            ],
          },
        ],
      });
      expect(f.notes.byId(f.drawing)!.drawing!.elements, hasLength(1));
      drawn.undo!.run();
      expect(f.notes.byId(f.drawing)!.drawing!.elements, isEmpty);
    });

    test('show_answers hides and shows the calculator, and undoes', () async {
      final result = await call('update_note', {
        'id': f.plain,
        'show_answers': false,
      });
      expect(f.notes.calculationsHidden(f.plain), isTrue);
      expect(result.activity, 'Hid answers in “Trip budget”');
      result.undo!.run();
      expect(f.notes.calculationsHidden(f.plain), isFalse);
    });
  });

  test('a read-only app can use every read tool and no other', () async {
    for (final name in McpTools.writeTools) {
      final result = await call(name, {'id': f.plain}, level: McpLevel.read);
      expect(result.error, contains('can only read'), reason: name);
    }
    expect(f.notes.byId(f.plain)!.isTrashed, isFalse);
    final read = await call('read_note', {'id': f.plain}, level: McpLevel.read);
    expect(read.error, isNull);
  });

  group('set_task_due gives a task a day or a time (KAP-1034)', () {
    late McpTaskBook book;
    late McpLibrary dated;
    late McpTools dueTools;
    late String taxi;

    setUp(() async {
      book = McpTaskBook();
      dated = McpLibrary(
        notes: f.notes,
        engine: () => f.engine,
        isLocked: (note) => f.locked.contains(note.id),
        canEditShared: (note) => editable.contains(note.id),
        taskEntry: book.entryAt,
        saveTaskEntry: book.save,
      );
      dueTools = McpTools(dated);
      final task = dated
          .tasksIn(f.notes.byId(f.plain)!)
          .firstWhere((task) => task.text == 'Book taxi');
      taxi = task.id;
      book.entryAt(task.note, task.line);
    });

    Future<McpToolResult> due(
      Map<String, Object?> args, {
      McpLevel level = McpLevel.change,
    }) =>
        dueTools.call('set_task_due', {'task_id': taxi, ...args}, level: level);

    TaskEntry entry() =>
        book.entries.values.singleWhere((each) => each.words.v == 'Book taxi');

    test('sets a day alone, changes it to a time with a reminder and takes '
        'it off the calendar, each with its own Undo', () async {
      final day = await due({'due': '2027-01-08'});
      expect(day.error, isNull);
      expect((day.output!['task']! as Map)['due'], '2027-01-08');
      expect((day.output!['task']! as Map).containsKey('time'), isFalse);
      expect(day.activity, 'Put a task in “Trip budget” on Fri 8 Jan');
      expect(entry().onDay, DateTime(2027, 1, 8));
      expect(entry().time.v, isNull);

      final timed = await due({
        'due': '2027-01-08',
        'time': '18:30',
        'remind': true,
      });
      expect((timed.output!['task']! as Map)['time'], '18:30');
      expect(
        timed.activity,
        'Put a task in “Trip budget” at 18:30 on Fri 8 Jan, with a reminder',
      );
      expect(
        entry().time.v,
        TaskTime(DateTime(2027, 1, 8), 18 * 60 + 30, alert: true),
      );
      expect(day.undo!.possible(), isFalse, reason: 'it has moved since');

      final cleared = await due({'due': null});
      expect((cleared.output!['task']! as Map).containsKey('due'), isFalse);
      expect(cleared.activity, 'Took a task in “Trip budget” off the calendar');
      expect(entry().placedDay, isNull);

      expect(cleared.undo!.possible(), isTrue);
      cleared.undo!.run();
      expect(
        entry().time.v,
        TaskTime(DateTime(2027, 1, 8), 18 * 60 + 30, alert: true),
      );
      expect(cleared.undo!.possible(), isFalse);
      timed.undo!.run();
      expect(entry().time.v, isNull);
      expect(entry().onDay, DateTime(2027, 1, 8));
      day.undo!.run();
      expect(entry().placedDay, isNull);
    });

    test('a time without a reminder rings nothing', () async {
      await due({'due': '2027-01-08', 'time': '07:05'});
      expect(
        entry().time.v,
        TaskTime(DateTime(2027, 1, 8), 7 * 60 + 5, alert: false),
      );
      expect(entry().time.v!.alert, isFalse);
    });

    test(
      'a repeat moves with its new day, and goes when it has none',
      () async {
        final friday = DateTime(2027, 1, 1);
        final rule = TaskRepeat.weekly(friday);
        book.save(
          entry().copyWith(
            time: Stamped(TaskTime(friday, 9 * 60, alert: false), 2),
            repeat: Stamped(rule, 2),
            touchedAt: 2,
          ),
        );
        await due({'due': '2027-01-08'});
        expect(entry().onDay, DateTime(2027, 1, 8));
        expect(entry().repeat.v, rule);
        final cleared = await due({'due': null});
        expect(entry().repeat.v, isNull);
        cleared.undo!.run();
        expect(entry().repeat.v, rule);
        expect(entry().onDay, DateTime(2027, 1, 8));
      },
    );

    test('the same day again changes nothing and offers no Undo', () async {
      await due({'due': '2027-01-08'});
      final again = await due({'due': '2027-01-08'});
      expect(again.error, isNull);
      expect(again.undo, isNull);
      expect(again.activity, 'Left a task in “Trip budget” where it was');
    });

    test('Undo is refused once the note can no longer be changed', () async {
      final day = await due({'due': '2027-01-08'});
      f.notes.archive(f.plain);
      expect(day.undo!.possible(), isFalse);
    });

    test('is refused what it can’t do, and changes nothing', () async {
      Future<String?> refusal(Map<String, Object?> args) async {
        final result = await due(args);
        expect(result.output, isNull, reason: '$args');
        return result.error;
      }

      expect(await refusal({}), 'due is required.');
      expect(
        await refusal({'due': null, 'time': '09:00'}),
        'A time needs a day: give due too.',
      );
      expect(
        await refusal({'due': '2027-01-08', 'remind': true}),
        'A reminder needs a time: give time too.',
      );
      for (final time in ['24:00', '09:60', '9:30', 'noon']) {
        expect(
          await refusal({'due': '2027-01-08', 'time': time}),
          'time is HH:MM, from 00:00 to 23:59.',
          reason: time,
        );
      }
      expect(entry().placedDay, isNull);
      expect(
        (await due({'due': '2027-01-08'}, level: McpLevel.read)).error,
        contains('can only read'),
      );
      expect(entry().placedDay, isNull);
    });

    test('is refused for an archived, view-only or Free-locked note, and where '
        'tasks keep no records', () async {
      Future<String?> on(String noteId) async {
        final id = dated.tasksIn(f.notes.byId(noteId)!).first.id;
        return (await dueTools.call('set_task_due', {
          'task_id': id,
          'due': '2027-01-08',
        }, level: McpLevel.change)).error;
      }

      expect(await on(f.archived), 'Archived notes are read-only.');
      expect(
        await on(f.shared),
        'This note is shared with the person to view only.',
      );
      f.locked.add(f.plain);
      expect(await on(f.plain), 'Read-only on Free.');
      f.locked.remove(f.plain);
      expect(
        book.entries.values.where((each) => each.placedDay != null),
        isEmpty,
      );

      final bare = McpTools(McpLibrary(notes: f.notes, engine: () => f.engine));
      expect(
        (await bare.call('set_task_due', {
          'task_id': taxi,
          'due': '2027-01-08',
        }, level: McpLevel.change)).error,
        'Tasks can’t be given a day here.',
      );
    });
  });
}
