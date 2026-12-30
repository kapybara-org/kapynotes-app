import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/ai/lookups.dart';
import 'package:kapy_notes/calc/engine.dart';
import 'package:kapy_notes/calc/format.dart';
import 'package:kapy_notes/data/folders.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/tags.dart';
import 'package:kapy_notes/mcp/mcp_library.dart';

import 'ai_fakes.dart';

/// A small library: notes on three days, a notebook and a tag, a Hidden note
/// with a notebook and a tag of its own, and a deleted one.
class _World {
  _World._(this.notes, this.folders, this.tags, this.library);

  final NotesStore notes;
  final FolderStore folders;
  final TagStore tags;
  final McpLibrary library;
  final ids = <String, String>{};
  var now = DateTime(2026, 11, 3, 9);

  static Future<_World> build() async {
    final store = MemoryStore();
    late _World world;
    final notes = NotesStore(store, now: () => world.now);
    await notes.load();
    final folders = FolderStore(store);
    final tags = TagStore(store);
    final library = McpLibrary(
      notes: notes,
      engine: () => CalcEngine(grouping: DigitGrouping.indian),
      tags: tags,
      folders: folders,
    );
    world = _World._(notes, folders, tags, library);
    world.add('lease', 'Rent agreement\nThe lease runs to 31 August 2027.');
    world.now = DateTime(2026, 11, 14, 9);
    world.add('lisbon', 'Lisbon trip\nflights = 420\nhotel = 300');
    world.now = DateTime(2026, 11, 28, 9);
    world.add('groceries', 'Groceries\n☐ Buy milk\n☑ Buy eggs');
    world.add('diary', 'Secret diary\nThe lease is a secret.', hidden: true);
    world.add('old', 'Old lease draft\nlease words', trashed: true);
    final travel = folders.create('Travel')!.id;
    folders.file([world.ids['lisbon']!], travel);
    final private = folders.create('Private')!.id;
    folders.file([world.ids['diary']!], private);
    final binned = folders.create('Binned')!.id;
    folders.file([world.ids['old']!], binned);
    tags.addTag(world.ids['lisbon']!, tags.create('trips')!.id);
    tags.addTag(world.ids['diary']!, tags.create('feelings')!.id);
    tags.addTag(world.ids['old']!, tags.create('drafts')!.id);
    return world;
  }

  void add(
    String name,
    String body, {
    bool hidden = false,
    bool trashed = false,
  }) {
    final note = notes.create(body: body, hidden: hidden, authored: false);
    ids[name] = note.id;
    if (trashed) notes.trashAll([note.id]);
  }

  KapyLookups lookups({List<KapyChat> chats = const []}) => KapyLookups(
    library: library,
    chats: () => chats,
    now: () => DateTime(2026, 11, 30, 10),
    engine: () => CalcEngine(grouping: DigitGrouping.indian),
  );
}

Future<(Map<String, Object?>, List<String>)> run(
  KapyLookups lookups,
  String name,
  Map<String, Object?> arguments, {
  int room = KapyLookups.roundChars,
}) async {
  final lines = <String>[];
  final [result] = await lookups.run(
    [(id: 'r1c1', name: name, arguments: jsonEncode(arguments))],
    room: room,
    shown: lines.add,
  );
  expect(result.id, 'r1c1');
  return ((jsonDecode(result.content) as Map).cast<String, Object?>(), lines);
}

void main() {
  test('the library names only notebooks and tags a note Kapy AI may read '
      'carries, and stays the same for the whole question', () async {
    final world = await _World.build();
    final lookups = world.lookups();
    final first = lookups.overview();
    expect(first, {
      'today': '2026-11-30',
      'notes': 3,
      'notebooks': ['Travel'],
      'tags': ['trips'],
    });
    world.add('new', 'A new note');
    expect(lookups.overview(), same(first));
  });

  test('find_notes ranks by words, never finds a Hidden or deleted note, and '
      'hands out refs that read_notes reads whole', () async {
    final world = await _World.build();
    final lookups = world.lookups();
    expect(lookups.refOf(world.ids['groceries']!), 'n1');
    final (found, lines) = await run(lookups, 'find_notes', {'words': 'lease'});
    expect(lines, ['Looking for “lease”']);
    final notes = (found['notes']! as List).cast<Map>();
    expect([for (final note in notes) note['title']], ['Rent agreement']);
    expect(notes.single['ref'], 'n2');
    expect(notes.single['snippet'], 'The lease runs to 31 August 2027.');

    final (read, readLines) = await run(lookups, 'read_notes', {
      'refs': ['n2', 'n9'],
    });
    expect(readLines, ['Reading “Rent agreement”']);
    final whole = (read['notes']! as List).single as Map;
    expect(whole['text'], 'Rent agreement\nThe lease runs to 31 August 2027.');
    expect(read['not_found'], ['n9']);
    expect(lookups.read.keys, [world.ids['lease']]);
  });

  test('find_notes without words keeps the latest changed first within a '
      'day', () async {
    final world = await _World.build();
    for (var i = 0; i < 35; i++) {
      final minute = i * 17 % 35;
      world.now = DateTime(2026, 11, 29, 9, minute);
      world.add('note $minute', 'Note $minute');
    }
    final (found, _) = await run(world.lookups(), 'find_notes', {'limit': 40});
    expect(
      [for (final note in found['notes']! as List) (note as Map)['title']],
      [
        for (var minute = 34; minute >= 0; minute--) 'Note $minute',
        'Groceries',
        'Lisbon trip',
        'Rent agreement',
      ],
    );
  });

  test(
    'a ref given out for a note that is Hidden since reads as not found',
    () async {
      final world = await _World.build();
      final lookups = world.lookups();
      final ref = lookups.refOf(world.ids['lease']!);
      world.notes.hide(world.ids['lease']!);
      final (read, _) = await run(lookups, 'read_notes', {
        'refs': [ref],
      });
      expect(read['notes'], isEmpty);
      expect(read['not_found'], [ref]);
      expect(lookups.read, isEmpty);
    },
  );

  test('notebooks, tags and days narrow the notes, and a notebook only a '
      'Hidden note is in is no notebook', () async {
    final world = await _World.build();
    final lookups = world.lookups();
    final (inTravel, lines) = await run(lookups, 'find_notes', {
      'notebook': 'travel',
    });
    expect(lines, ['Looking in travel']);
    expect(
      [for (final n in inTravel['notes']! as List) n['title']],
      ['Lisbon trip'],
    );
    expect((inTravel['notes']! as List).single['notebook'], 'Travel');
    expect((inTravel['notes']! as List).single['tags'], ['trips']);

    final (private, _) = await run(lookups, 'find_notes', {
      'notebook': 'Private',
    });
    expect(
      private['error'],
      'No notebook called "Private". Notebooks: Travel.',
    );
    final (feelings, _) = await run(lookups, 'find_notes', {'tag': 'feelings'});
    expect(feelings['error'], isA<String>());
    expect(jsonEncode(feelings), isNot(contains('diary')));

    final (november, dayLines) = await run(lookups, 'read_notes', {
      'from': '2026-11-10',
      'to': '2026-11-30',
    });
    expect(dayLines, ['Reading 2 notes']);
    expect(
      [for (final n in november['notes']! as List) n['title']],
      ['Lisbon trip', 'Groceries'],
    );
    final (_, spanLines) = await run(lookups, 'find_notes', {
      'from': '2026-11-01',
      'to': '2026-11-30',
    });
    expect(spanLines, ['Looking at 1 to 30 November']);
    final (_, upToLines) = await run(lookups, 'find_notes', {
      'to': '2026-11-30',
    });
    expect(upToLines, ['Looking at notes up to 30 November']);
    final (_, fromLines) = await run(lookups, 'find_notes', {
      'from': '2026-11-01',
    });
    expect(fromLines, ['Looking at notes from 1 November']);
  });

  test('read_notes shows the calculator beside each line, and past what fits '
      'sends a digest of each note rather than dropping one', () async {
    final world = await _World.build();
    final lookups = world.lookups();
    final ref = lookups.refOf(world.ids['lisbon']!);
    final (read, _) = await run(lookups, 'read_notes', {
      'refs': [ref],
    });
    final text = ((read['notes']! as List).single as Map)['text'] as String;
    expect(text, contains('flights = 420  → 420'));

    for (var day = 1; day <= 20; day++) {
      world.add('day$day', 'Day $day\n${'words ' * 400}');
    }
    final [result] = await lookups.run([
      (id: 'r1c1', name: 'read_notes', arguments: '{"from":"2026-11-28"}'),
    ], room: 6000);
    expect(result.content.length, lessThanOrEqualTo(6000));
    final month = (jsonDecode(result.content) as Map)['notes'] as List;
    expect(month.length, greaterThan(5));
    expect(month.where((note) => note['digest'] == true), isNotEmpty);
  });

  test('a round keeps within its room however many calls it has', () async {
    final world = await _World.build();
    for (var day = 1; day <= 30; day++) {
      world.add('day$day', 'Day $day\n${'lease ' * 600}');
    }
    final lookups = world.lookups();
    final results = await lookups.run([
      for (var i = 1; i <= 6; i++)
        (id: 'r1c$i', name: 'read_notes', arguments: '{"from":"2026-11-01"}'),
    ], room: KapyLookups.roundChars);
    final total = results.fold(0, (sum, r) => sum + r.content.length);
    expect(total, lessThanOrEqualTo(KapyLookups.roundChars));
    expect(
      [for (final r in results) r.id],
      [for (var i = 1; i <= 6; i++) 'r1c$i'],
    );
  });

  test('list_tasks reads the to-dos of notes Kapy AI may read', () async {
    final world = await _World.build();
    final (tasks, lines) = await run(world.lookups(), 'list_tasks', {
      'status': 'all',
    });
    expect(lines, ['Looking at your to-dos']);
    expect(jsonEncode(tasks), contains('Buy milk'));
    expect(jsonEncode(tasks), isNot(contains('diary')));
  });

  test('find_chats returns the parts of earlier chats that match, with the '
      'answer to each question that does', () async {
    final world = await _World.build();
    KapyMessage said(String id, KapyRole role, String text) =>
        KapyMessage(id: id, role: role, text: text, at: DateTime(2026, 11, 20));
    final lookups = world.lookups(
      chats: [
        KapyChat(
          id: 'c1',
          title: 'Lisbon plans',
          createdAt: DateTime(2026, 11, 20),
          updatedAt: DateTime(2026, 11, 20),
          model: KapyModel.cloud,
          messages: [
            said('m1', KapyRole.user, 'Where should we stay in Alfama?'),
            said('m2', KapyRole.assistant, 'Near the castle.'),
            said('m3', KapyRole.user, 'And the weather?'),
            said('m4', KapyRole.assistant, 'Mild.'),
          ],
        ),
      ],
    );
    final (found, lines) = await run(lookups, 'find_chats', {
      'words': 'Alfama',
    });
    expect(lines, ['Looking for “Alfama” in your chats']);
    final chat = (found['chats']! as List).single as Map;
    expect(chat['chat'], 'Lisbon plans');
    expect(
      [for (final m in chat['messages'] as List) m['text']],
      ['Where should we stay in Alfama?', 'Near the castle.'],
    );
    expect(lookups.chatsRead, {'c1'});
  });

  test("find_chats tells a rich answer's pictures and links as words, never "
      "a note's id", () async {
    final world = await _World.build();
    final lookups = world.lookups(
      chats: [
        KapyChat(
          id: 'c1',
          title: 'Lisbon plans',
          createdAt: DateTime(2026, 11, 20),
          updatedAt: DateTime(2026, 11, 20),
          model: KapyModel.cloud,
          messages: [
            KapyMessage(
              id: 'm1',
              role: KapyRole.user,
              text: 'Show me the Alfama receipt',
              at: DateTime(2026, 11, 20),
            ),
            KapyMessage(
              id: 'm2',
              role: KapyRole.assistant,
              text:
                  '![the receipt](kapy:media/note-7f3a/aa11)\n\n'
                  'From [Alfama stay](kapy:note/note-7f3a).',
              at: DateTime(2026, 11, 20),
            ),
          ],
        ),
      ],
    );
    final (found, _) = await run(lookups, 'find_chats', {'words': 'Alfama'});
    final chat = (found['chats']! as List).single as Map;
    expect(
      [for (final m in chat['messages'] as List) m['text']],
      [
        'Show me the Alfama receipt',
        '[picture: the receipt]\n\nFrom Alfama stay.',
      ],
    );
  });

  test("find_chats quotes a draft by its title, without its marker lines "
      'or its id', () async {
    final world = await _World.build();
    final lookups = world.lookups(
      chats: [
        KapyChat(
          id: 'c1',
          title: 'Lisbon plans',
          createdAt: DateTime(2026, 11, 20),
          updatedAt: DateTime(2026, 11, 20),
          model: KapyModel.cloud,
          messages: [
            KapyMessage(
              id: 'm1',
              role: KapyRole.user,
              text: 'Make an Alfama packing list',
              at: DateTime(2026, 11, 20),
            ),
            KapyMessage(
              id: 'm2',
              role: KapyRole.assistant,
              text:
                  'Here it is.\n\n:::page Alfama list {#k7f2}\n'
                  '- [ ] Walking shoes\n:::',
              at: DateTime(2026, 11, 20),
            ),
          ],
        ),
      ],
    );
    final (found, _) = await run(lookups, 'find_chats', {'words': 'Alfama'});
    final chat = (found['chats']! as List).single as Map;
    expect(
      [for (final m in chat['messages'] as List) m['text']],
      [
        'Make an Alfama packing list',
        'Here it is.\n\nAlfama list\n- [ ] Walking shoes',
      ],
    );
  });

  test('calculate uses the app\'s calculator, one line at a time', () async {
    final world = await _World.build();
    final lookups = world.lookups();
    final (sum, lines) = await run(lookups, 'calculate', {
      'expression': '649 + 119 + 219',
    });
    expect(lines, ['Adding up']);
    expect(sum, {'expression': '649 + 119 + 219', 'value': '987'});
    final (two, _) = await run(lookups, 'calculate', {'expression': '1\n2'});
    expect(two['error'], isA<String>());
  });

  test(
    'broken arguments and unknown lookups say so and change nothing',
    () async {
      final world = await _World.build();
      final lookups = world.lookups();
      final results = await lookups.run([
        (id: 'a', name: 'find_notes', arguments: 'not json'),
        (id: 'b', name: 'delete_note', arguments: '{}'),
      ], room: 1000);
      expect(jsonDecode(results[0].content), containsPair('found', 3));
      expect(jsonDecode(results[1].content), {'error': 'no such lookup'});
      expect(world.notes.notes.length, 3);
    },
  );
}
