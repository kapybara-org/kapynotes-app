import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/data/note_format.dart';
import 'package:kapy_notes/mcp/mcp_library.dart';
import 'package:kapy_notes/mcp/mcp_tools.dart';

import '../crdt/helpers.dart' show bold, image;
import 'mcp_test_helpers.dart';

/// Text writes as one step each: where the new text is, and Undo.
void main() {
  late McpFixture f;
  setUp(() => f = McpFixture());

  String body(String id) => f.notes.byId(id)!.body;

  NoteFormatRange italic(int start, int end) =>
      NoteFormatRange(start: start, end: end, format: NoteFormat.italic);

  Matcher refusedWith(String message) =>
      throwsA(isA<McpRefusal>().having((r) => r.message, 'message', message));

  String note(String text) => f.notes.create(body: text, authored: false).id;

  group('Undo', () {
    test('takes an append back exactly, then is spent', () {
      final before = body(f.plain);
      final written = f.library.append(f.plain, 'Remember the charger');
      expect(written.changed, [
        (start: before.length, end: before.length + 21),
      ]);
      expect(written.undo!.possible(), isTrue);
      written.undo!.run();
      expect(body(f.plain), before);
      expect(written.undo!.possible(), isFalse);
    });

    test('takes an added task back', () {
      final before = body(f.plain);
      final added = f.library.addTask(f.plain, 'Print tickets');
      expect(added.task.text, 'Print tickets');
      added.undo!.run();
      expect(body(f.plain), before);
    });

    test('puts back the words, styles and attachment places an edit moved', () {
      final id = f.notes.create(authored: false).id;
      f.notes.updateDocument(
        id,
        'Head\n\uFFFC bold words',
        [bold(7, 11), italic(0, 4)],
        [image(5)],
      );
      final written = f.library.edit(id, [
        const McpReplace(find: 'bold words', replacement: 'plain'),
        const McpReplace(find: 'Head', replacement: 'Heading'),
      ]);
      expect(body(id), 'Heading\n\uFFFC plain');
      expect(written.changed, [(start: 0, end: 7), (start: 10, end: 15)]);
      written.undo!.run();
      final back = f.notes.byId(id)!;
      expect(back.body, 'Head\n\uFFFC bold words');
      expect(back.formats, [italic(0, 4), bold(7, 11)]);
      expect(back.attachments.single.offset, 5);
    });

    test('keeps typing elsewhere in the note, before or after the change', () {
      final id = note('Plan\nmilk\neggs\nend');
      final written = f.library.edit(id, [
        const McpReplace(find: 'eggs', replacement: 'two dozen eggs'),
      ]);
      f.notes.updateBody(id, 'Plan for Sunday\nmilk\ntwo dozen eggs\nend');
      expect(written.undo!.possible(), isTrue);
      f.notes.updateBody(id, 'Plan for Sunday\nmilk\ntwo dozen eggs\nthe end');
      expect(written.undo!.possible(), isTrue);
      written.undo!.run();
      expect(body(id), 'Plan for Sunday\nmilk\neggs\nthe end');
    });

    test('keeps typing between two changes it made', () {
      final id = note('A\none\nmiddle\ntwo\nZ');
      final written = f.library.edit(id, [
        const McpReplace(find: 'one', replacement: 'ONE'),
        const McpReplace(find: 'two', replacement: 'TWO'),
      ]);
      f.notes.updateBody(id, 'A\nONE\nthe middle bit\nTWO\nZ');
      written.undo!.run();
      expect(body(id), 'A\none\nthe middle bit\ntwo\nZ');
    });

    test('is not possible once its own words were changed', () {
      final id = note('Plan\nmilk');
      final written = f.library.append(id, 'eggs and bread');
      f.notes.updateBody(id, 'Plan\nmilk\neggs, butter and bread');
      expect(written.undo!.possible(), isFalse);
      written.undo!.run();
      expect(body(id), 'Plan\nmilk\neggs, butter and bread');
    });

    test('is not possible once the note is hidden, archived or gone', () {
      for (final put in <void Function(String)>[
        f.notes.hide,
        f.notes.archive,
        f.notes.delete,
      ]) {
        final id = note('Plan\nmilk');
        final written = f.library.append(id, 'eggs');
        put(id);
        expect(written.undo!.possible(), isFalse);
      }
    });

    test('a write that changes nothing has none', () {
      final id = note('Plan\nmilk');
      final written = f.library.edit(id, [
        const McpReplace(find: 'milk', replacement: 'milk'),
      ]);
      expect(written.undo, isNull);
    });
  });

  group('Insert', () {
    test('goes on lines of its own after or before a line, or at the end', () {
      final id = note('Kyoto\n## Plan\nDay one\nDay two');
      final written = f.library.edit(id, [
        const McpInsert(anchor: 'Plan', text: 'Arrive Friday\n'),
        const McpInsert(
          anchor: 'Day two',
          before: true,
          text: '- [ ] rail pass',
        ),
        const McpInsert(text: 'Sources'),
      ]);
      expect(
        body(id),
        'Kyoto\n## Plan\nArrive Friday\nDay one\n- [ ] rail pass\nDay two\n'
        'Sources',
      );
      final text = body(id);
      expect(
        [
          for (final range in written.changed)
            text.substring(range.start, range.end),
        ],
        ['\nArrive Friday', '- [ ] rail pass\n', '\nSources'],
      );
      written.undo!.run();
      expect(body(id), 'Kyoto\n## Plan\nDay one\nDay two');
    });

    test('several at one place go in the order given', () {
      final id = note('Budget\nhotel = 300\nsnippet');
      final written = f.library.edit(id, [
        const McpInsert(anchor: 'hotel = 300', text: 'taxi = 500'),
        const McpInsert(text: 'total = hotel + taxi'),
        const McpInsert(anchor: 'snippet', before: true, text: '> quote'),
        const McpReplace(find: 'snippet', replacement: 'code'),
      ]);
      expect(
        body(id),
        'Budget\nhotel = 300\ntaxi = 500\n> quote\ncode\ntotal = hotel + taxi',
      );
      written.undo!.run();
      expect(body(id), 'Budget\nhotel = 300\nsnippet');
      expect(
        () => f.library.edit(id, [
          const McpReplace(find: 'hotel', replacement: 'room'),
          const McpReplace(find: 'hotel = 300', replacement: 'x'),
        ]),
        refusedWith('Two of those edits overlap.'),
      );
    });

    test('before the first line goes at the very start', () {
      final id = note('Kyoto\nDay one');
      f.library.edit(id, [
        const McpInsert(anchor: 'Kyoto', before: true, text: 'Draft'),
      ]);
      expect(body(id), 'Draft\nKyoto\nDay one');
    });

    test('needs its anchor in the note exactly once', () {
      final id = note('Kyoto\nday\nday');
      expect(
        () => f.library.edit(id, [const McpInsert(anchor: 'Osaka', text: 'x')]),
        refusedWith('“Osaka” isn’t in the note.'),
      );
      expect(
        () => f.library.edit(id, [const McpInsert(anchor: 'day', text: 'x')]),
        refusedWith(
          '“day” is in the note 2 times. Say which occurrence, or all.',
        ),
      );
      expect(
        () => f.library.edit(id, [const McpInsert(anchor: 'Kyoto', text: ' ')]),
        refusedWith('There’s no text to add.'),
      );
      expect(body(id), 'Kyoto\nday\nday');
    });

    test('carries the styles it was given, and so does a replacement', () {
      final id = note('Kyoto\nbest time: April');
      f.library.edit(id, [
        McpInsert(
          anchor: 'Kyoto',
          text: 'When to go',
          formats: [
            const NoteFormatRange(
              start: 0,
              end: 10,
              format: NoteFormat.subtitle,
            ),
          ],
        ),
        McpReplace(find: 'April', replacement: 'April', formats: [bold(0, 5)]),
      ]);
      final written = f.notes.byId(id)!;
      expect(written.body, 'Kyoto\nWhen to go\nbest time: April');
      expect(written.formats, [
        const NoteFormatRange(start: 6, end: 16, format: NoteFormat.subtitle),
        bold(28, 33),
      ]);
    });

    test('a change of styles alone is written, and Undo takes it off', () {
      final id = note('Due 3 Dec');
      final written = f.library.edit(id, [
        McpReplace(find: '3 Dec', replacement: '3 Dec', formats: [bold(0, 5)]),
      ]);
      expect(f.notes.byId(id)!.formats, [bold(4, 9)]);
      written.undo!.run();
      expect(f.notes.byId(id)!.formats, isEmpty);
    });
  });

  test('plan says where every edit lands and writes nothing', () {
    final id = note('Plan\nmilk\neggs');
    final planned = f.library.plan(id, [
      const McpReplace(find: 'eggs', replacement: 'bread'),
      const McpInsert(text: 'rice'),
    ]);
    expect(planned.regions.map((r) => (r.start, r.end, r.text)), [
      (10, 14, 'bread'),
      (14, 14, '\nrice'),
    ]);
    expect(body(id), 'Plan\nmilk\neggs');
    expect(
      () => f.library.plan(f.hidden, [const McpInsert(text: 'x')]),
      refusedWith(McpLibrary.notFound),
    );
    expect(
      () => f.library.plan(id, [
        for (var i = 0; i < 3; i++) McpInsert(anchor: 'milk', text: '$i'),
      ], limit: 2),
      refusedWith('That’s more than 2 edits at once.'),
    );
  });

  group('MCP tools', () {
    late McpTools tools;
    setUp(() => tools = McpTools(f.library));

    test('edit_note, append_to_note and add_task can each be undone', () async {
      final before = body(f.plain);
      final results = [
        await tools.call('edit_note', {
          'id': f.plain,
          'edits': [
            {'find': '420', 'replacement': '450'},
          ],
        }, level: McpLevel.change),
        await tools.call('append_to_note', {
          'id': f.plain,
          'text': 'Charger',
        }, level: McpLevel.change),
        await tools.call('add_task', {
          'note_id': f.plain,
          'text': 'Print tickets',
        }, level: McpLevel.change),
      ];
      for (final result in results.reversed) {
        expect(result.error, isNull);
        expect(result.undo!.possible(), isTrue);
        result.undo!.run();
      }
      expect(body(f.plain), before);
    });
  });
}
