import 'dart:math' as math;

import 'package:flutter/services.dart' show TextRange;
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/data/task_lines.dart';
import 'package:kapy_notes/ui/editor/markdown_syntax.dart';
import 'package:kapy_notes/ui/notes_list.dart';

/// Notes whose task lines sit in, beside and out of every kind of code block
/// the editor draws.
const _notes = <String>[
  'Trip\n```\n- [ ] Book tickets\n- [ ] Pack bags\n```\n- [ ] Real one',
  'Trip\n~~~\n- [ ] Book tickets\n~~~\n☐ Real one',
  'Trip\n```sh\n- [ ] still code, never closed\n☐ so is this',
  'Trip\n~~~\n- [ ] a backtick fence does not close a tilde one\n```\n- [ ] still code',
  'Trip\n````\n```\n- [ ] a shorter fence does not close it\n````\n- [ ] out again',
  'Packing\n- Clothes\n  ```\n  - [ ] code inside a list item\n  ```\n- [ ] after the list item',
  '> Quoted\n> ```\n> - [ ] code in a quote\n> ```\n- [ ] after the quote',
  'Words\n\n    - [ ] indented code\n    ☐ also code\n\n- [ ] a real task',
  'Words\n\n\t- [ ] a tab is four columns\n\n- [ ] a real task',
  '- [ ] Parent\n    - [ ] four spaces under an item is a smaller task\n        - [ ] and deeper',
  'Words\n    - [ ] four spaces after a paragraph continue it\n',
  'Use ```code``` inline\n- [ ] still a task',
  'Not a fence: ``\n- [ ] task',
  'Fence after tasks\n- [ ] one\n- [ ] two\n```',
  '```\n- [ ] code from the first line',
  'Title\n   ```\n- [ ] three spaces still open a fence\n   ```\n- [ ] out',
  'Title\n```\r\n- [ ] carriage returns\r\n```\r\n- [ ] out',
  'Sums\n2*3*4\n```\n- [ ] code 2*3\n```\n- [ ] 4*5 out',
  'Formula\n\$\$\n```\n\$\$\n- [ ] the fence is inside a formula',
  'Table\n| a | b |\n| --- | --- |\n| ``` | x |\n- [ ] after a table',
  '<div>\n```\n</div>\n\n- [ ] after HTML',
  '1. Step\n   ```\n   - [ ] code in a numbered item\n   ```\n2. Next\n- [ ] out',
];

List<TextRange> _editorBlocks(String text) =>
    MarkdownAnalyzer().analyze(text).codeBlocks;

/// The task lines whose line the editor draws in a code block.
List<int> _drawnAsCode(String text) {
  final code = _editorBlocks(text);
  final all = readTaskLines(text);
  return [
    for (final line in [...all.tasks, ...all.inCode])
      if (code.any((block) => block.start < line.end && block.end > line.start))
        line.start,
  ]..sort();
}

/// A note put together from pieces that open, close, indent and quote code,
/// in any order, for what the hand-written notes miss.
String _shuffled(math.Random random) {
  const pieces = [
    '```',
    '```js',
    '~~~',
    '````',
    '- [ ] task',
    '☐ glyph task',
    '  - [x] done task',
    '    - [ ] indented',
    '\t☐ tabbed',
    '> ```',
    '> - [ ] quoted',
    '- item',
    '  ```',
    '1. step',
    '',
    'words',
    '# Heading',
    '| a | b |',
    '| --- | --- |',
    '\$\$',
    '<pre>',
  ];
  return [
    for (var i = 0; i < 4 + random.nextInt(20); i++)
      pieces[random.nextInt(pieces.length)],
  ].join('\n');
}

void main() {
  group('markdownCodeBlocks', () {
    test('finds every block the editor draws as code, and nothing else', () {
      for (final text in _notes) {
        expect(markdownCodeBlocks(text), _editorBlocks(text), reason: text);
        expect(
          markdownCodeBlocks(text),
          MarkdownAnalyzer.analyzeWhole(text).codeBlocks,
          reason: text,
        );
      }
    });

    test('agrees with the editor on notes made of shuffled pieces', () {
      final random = math.Random(1030);
      for (var i = 0; i < 1500; i++) {
        final text = _shuffled(random);
        expect(markdownCodeBlocks(text), _editorBlocks(text), reason: text);
      }
    });

    test('an empty note has none', () {
      expect(markdownCodeBlocks(''), isEmpty);
    });
  });

  group('a task line drawn as code', () {
    test('is text, exactly where the editor draws code', () {
      for (final text in _notes) {
        expect(
          [for (final line in readTaskLines(text).inCode) line.start],
          _drawnAsCode(text),
          reason: text,
        );
      }
      final random = math.Random(311);
      for (var i = 0; i < 1500; i++) {
        final text = _shuffled(random);
        expect(
          [for (final line in readTaskLines(text).inCode) line.start],
          _drawnAsCode(text),
          reason: text,
        );
      }
    });

    test('in a fence, closed or left open, with backticks or tildes', () {
      List<String> words(String text) => [
        for (final line in taskLines(text))
          text.substring(line.textStart, line.end),
      ];
      expect(words(_notes[0]), ['Real one']);
      expect(words(_notes[1]), ['Real one']);
      expect(words(_notes[2]), isEmpty);
      expect(words(_notes[3]), isEmpty);
      expect(words(_notes[4]), ['out again']);
    });

    test('inside a list item, a quote, or indented as code', () {
      List<String> words(String text) => [
        for (final line in taskLines(text))
          text.substring(line.textStart, line.end),
      ];
      expect(words(_notes[5]), ['after the list item']);
      expect(words(_notes[7]), ['a real task']);
      expect(words(_notes[8]), ['a real task']);
      expect(words(_notes[21]), ['out']);
    });

    test('never takes a task that is not in code', () {
      List<String> words(String text) => [
        for (final line in taskLines(text))
          text.substring(line.textStart, line.end),
      ];
      expect(words(_notes[9]), [
        'Parent',
        'four spaces under an item is a smaller task',
        'and deeper',
      ]);
      expect(words(_notes[11]), ['still a task']);
      expect(words(_notes[12]), ['task']);
      expect(words(_notes[13]), ['one', 'two']);
      expect(words(_notes[18]), ['the fence is inside a formula']);
      expect(readTaskLines(_notes[9]).inCode, isEmpty);
    });

    test("is left out of a note's count in the list", () {
      final note = Note(
        id: 'n',
        body: '```\n- [ ] Book tickets\n- [x] Pack bags\n```\n- [ ] Real one',
        createdAt: DateTime(2026, 12, 27),
        updatedAt: DateTime(2026, 12, 27),
      );
      final glance = NoteGlance.of(note, null);
      expect((glance.done, glance.boxes), (0, 1));
    });

    test('the same note read twice gives the same lines', () {
      final first = readTaskLines(_notes[0]);
      final again = readTaskLines(_notes[0]);
      expect(
        [for (final line in again.tasks) line.start],
        [for (final line in first.tasks) line.start],
      );
      expect(
        [for (final line in again.inCode) line.start],
        [for (final line in first.inCode) line.start],
      );
    });
  });
}
