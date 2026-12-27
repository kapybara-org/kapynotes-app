import 'package:dart_markdown/dart_markdown.dart' as md;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/data/task_lines.dart';
import 'package:kapy_notes/paste/paste_insertion.dart';
import 'package:kapy_notes/paste/paste_tree.dart';
import 'package:kapy_notes/ui/editor/markdown_syntax.dart';

/// Pastes [pasted] at the | in [note] and returns the note with the caret
/// shown as | again.
String paste(
  String note,
  String pasted, {
  PasteTarget target = PasteTarget.text,
}) {
  final start = note.indexOf('|');
  final end = note.lastIndexOf('|');
  final text = note.replaceAll('|', '');
  final selection = TextSelection(
    baseOffset: start,
    extentOffset: end == start ? start : end - 1,
  );
  final insertion = planPaste(
    note: text,
    selection: selection,
    output: PasteOutput(text: pasted),
    target: target,
    clipboardText: target == PasteTarget.text ? null : pasted,
  );
  return '${text.substring(0, insertion.start)}${insertion.text}|'
      '${text.substring(insertion.end)}';
}

/// The rows of each table a standard Markdown reader finds in [note], with
/// the caret's | taken out.
List<int> readerTables(String note) {
  final rows = <int>[];
  void visit(md.Node node) {
    if (node is! md.Element) return;
    if (node.type == 'table') {
      rows.add(
        node.children
            .whereType<md.Element>()
            .expand((part) => part.children)
            .length,
      );
      return;
    }
    node.children.forEach(visit);
  }

  md.Markdown(
    enableTaskList: true,
  ).parse(note.replaceFirst(RegExp(r'\|$'), '')).forEach(visit);
  return rows;
}

void main() {
  test('a paste into an empty note goes in as written', () {
    expect(paste('|', '# Title\n\n- one\n- two'), '# Title\n\n- one\n- two|');
  });

  test('words pasted mid-line join the line on both sides', () {
    expect(paste('abc|def', 'one\n\ntwo'), 'abcone\n\ntwo|def');
  });

  test("the first pasted line takes on the line's kind", () {
    expect(paste('abc|', '# Title\n\npara'), 'abcTitle\n\npara|');
    expect(paste('- |', '- one\n- two'), '- one\n- two|');
    expect(paste('- |', '# Big'), '- Big|');
  });

  test('lines pasted into a list become more of its items', () {
    expect(paste('- apples|', 'pears\nplums'), '- applespears\n- plums|');
    expect(paste('1. a|', 'x\ny\nz'), '1. ax\n2. y\n3. z|');
    expect(paste('  - [ ] a|', 'b\nc'), '  - [ ] ab\n  - [ ] c|');
    expect(paste('- a|', 'b\n\nc'), '- ab\n- c|');
    expect(
      paste('- [ ] milk|', 'eggs\n\nbread\n\n\nbutter'),
      '- [ ] milkeggs\n- [ ] bread\n- [ ] butter|',
    );
    expect(paste('- a|', 'b\n\n| not a table'), '- ab\n- | not a table|');
  });

  test('pasted items keep their nesting inside a nested item', () {
    expect(paste('  - |', '- one\n  - two'), '  - one\n    - two|');
  });

  test("a caret in front of a line's structure pastes after it", () {
    expect(paste('|- item', 'one\ntwo'), '- one\n- two|item');
    expect(paste('|# Heading', 'one\ntwo'), '# one\ntwo|Heading');
    expect(paste('|> quote', 'one'), '> one|quote');
    expect(paste('|  - nested', 'one\ntwo'), '  - one\n  - two|nested');
  });

  test("a caret anywhere in a line's structure pastes as at its words", () {
    for (final (marker, words) in [
      ('# ', 'Heading'),
      ('- ', 'item'),
      ('> ', 'quote'),
      ('  - ', 'nested'),
      (' ', 'indented'),
    ]) {
      for (final pasted in ['one', 'one\ntwo', '**big** news\n- more']) {
        final expected = paste('$marker|$words', pasted);
        for (var at = 0; at < marker.length; at++) {
          final note =
              '${marker.substring(0, at)}|${marker.substring(at)}$words';
          expect(paste(note, pasted), expected, reason: '$note + $pasted');
        }
      }
    }
  });

  test('a selection that takes in a line\'s structure is replaced as '
      'written', () {
    expect(paste('|  - a\n- b|', 'x\ny'), 'x\ny|');
  });

  test('lines pasted into a quote stay in it', () {
    expect(paste('> a|', 'b\n\nc'), '> ab\n>\n> c|');
  });

  test('a block that cannot share a line gets its own', () {
    expect(
      paste('abc|', '| a | b |\n| --- | --- |\n| 1 | 2 |'),
      'abc\n| a | b |\n| --- | --- |\n| 1 | 2 ||',
    );
    expect(paste('|def', '```\ncode\n```'), '```\ncode\n```\n|def');
    expect(paste('- |', '￼'), '￼|');
  });

  group('a pasted table stays a table', () {
    const table =
        '| Item | Cost |\n| --- | --- |\n| Coffee | 120 |\n| Tea | 80 |';
    String rows(String continuation) =>
        table.split('\n').map((row) => '$continuation$row').join('\n');

    for (final (where, note, expected) in [
      ('on a plain paragraph line', 'Shopping|', 'Shopping\n$table|'),
      ('in a blank note', '|', '$table|'),
      (
        'at the end of the last task, where a click below it puts the caret',
        'Groceries\n- [ ] milk\n- [ ] eggs|',
        'Groceries\n- [ ] milk\n- [ ] eggs\n$table|',
      ),
      (
        'at the end of a task between others',
        '- [ ] milk|\n- [ ] eggs',
        '- [ ] milk\n$table|\n- [ ] eggs',
      ),
      (
        'on the empty task Return leaves',
        '- [ ] milk\n- [ ] eggs\n- [ ] |',
        '- [ ] milk\n- [ ] eggs\n$table|',
      ),
      ('at the end of a ☐ task', '☐ milk|', '☐ milk\n$table|'),
      ('on an empty ☐ task', '☐ milk\n☐ |', '☐ milk\n$table|'),
      ('at the end of a bullet', '- one|\n- two', '- one\n$table|\n- two'),
      ('on an empty bullet', '- one\n- |', '- one\n$table|'),
      ('at the end of a numbered item', '1. one|', '1. one\n$table|'),
      ('on an empty numbered item', '1. one\n2. |', '1. one\n$table|'),
      (
        'at the end of a nested task',
        '- [ ] a\n  - [ ] b|',
        '- [ ] a\n  - [ ] b\n${rows('  ')}|',
      ),
      (
        'at the end of a task in a quote',
        '> - [ ] a|',
        '> - [ ] a\n${rows('> ')}|',
      ),
    ]) {
      test(where, () {
        final caret = note.indexOf('|');
        final before = note.replaceFirst('|', '');
        expect(paste(note, table), expected);

        final insertion = planPaste(
          note: before,
          selection: TextSelection.collapsed(offset: caret),
          output: const PasteOutput(text: table),
        );
        final after = before.replaceRange(
          insertion.start,
          insertion.end,
          insertion.text,
        );
        expect(taskLines(after).length, taskLines(before).length);
        final tables = MarkdownAnalyzer.analyzeWhole(after).tables;
        expect(tables, hasLength(1));
        expect(tables.single.rows, hasLength(3));
      });
    }

    test('without the pipes at either end', () {
      expect(
        paste('- [ ] eggs|', 'Item | Cost\n--- | ---\nCoffee | 120'),
        '- [ ] eggs\nItem | Cost\n--- | ---\nCoffee | 120|',
      );
    });

    test('after words that join the item', () {
      expect(paste('- [ ] a|', 'Prices\n$table'), '- [ ] aPrices\n$table|');
    });

    test('every table in the paste, not only the first', () {
      final note = paste('- a|', '$table\nNotes\n$table');
      expect(note, '- a\n$table\n- Notes\n$table|');
      expect(
        MarkdownAnalyzer.analyzeWhole(
          note.replaceFirst(RegExp(r'\|$'), ''),
        ).tables,
        hasLength(2),
      );
    });

    test('without outer pipes, before words after the caret', () {
      expect(
        paste('- [ ] a|b', 'Item | Cost\n--- | ---\nCoffee | 120'),
        '- [ ] a\nItem | Cost\n--- | ---\nCoffee | 120\n|b',
      );
    });

    // KAP-919: a reader of the note's markdown runs a table on to the next
    // blank line, so the blank lines that part a table from what follows stay.
    test('two tables a blank line apart stay two tables', () {
      const second = '| Day | Hours |\n| --- | --- |\n| Mon | 6 |';
      for (final note in ['- [ ] a|', '- a|', '☐ a|', '1. a|']) {
        final pasted = paste(note, '$table\n\n$second');
        final head = note.replaceFirst('|', '');
        expect(pasted, '$head\n$table\n\n$second|', reason: note);
        expect(readerTables(pasted), [3, 2], reason: note);
      }
    });

    test('a blank line between a table and words stays', () {
      expect(
        paste('- [ ] a|', 'Prices\n\n$table\n\nPaid on Monday'),
        '- [ ] aPrices\n\n$table\n\n- [ ] Paid on Monday|',
      );
      expect(readerTables(paste('- a|', '$table\n\nNotes\n\n$table')), [3, 3]);
      expect(
        paste('> - a|', '$table\n\n$table'),
        '> - a\n${rows('> ')}\n>\n${rows('> ')}|',
      );
      expect(
        paste('- [ ] a\n  - [ ] b|', '$table\n\n$table'),
        '- [ ] a\n  - [ ] b\n${rows('  ')}\n\n${rows('  ')}|',
      );
    });

    test('a blank line before the whole paste is still dropped', () {
      expect(paste('- a|', '\n$table'), '- a\n$table|');
    });
  });

  test('a web address pasted over words links them', () {
    expect(
      paste('see |the docs|', ' https://example.com/a_b\n'),
      'see [the docs](https://example.com/a_b)|',
    );
    expect(paste('see |two\nlines|', 'https://e.com'), 'see https://e.com|');
  });

  test('code and table cells take only the words', () {
    expect(
      paste('|', '**bold**\nline', target: PasteTarget.code),
      '**bold**\nline|',
    );
    expect(
      paste('|', 'a | b\nnext', target: PasteTarget.table),
      r'a \| b<br>next|',
    );
  });

  test('pictures keep their offsets through the planning', () {
    final insertion = planPaste(
      note: '- a',
      selection: const TextSelection.collapsed(offset: 3),
      output: const PasteOutput(
        text: 'b\n￼\nc',
        images: [PastedImage(2, PasteImage(src: 'https://e.com/x.png'))],
      ),
    );
    expect(insertion.text, 'b\n￼\n- c');
    expect(insertion.images.single.offset, 2);
  });

  group('a heading pasted first into a blank note (KAP-1030)', () {
    String? named(String text) => namedByHeading(PasteOutput(text: text))?.text;

    test('names the note, and is not written again under it', () {
      expect(
        named('# Trip budget\n\nFlights and hotels for March.\n\n- [ ] Book'),
        'Trip budget\nFlights and hotels for March.\n\n- [ ] Book',
      );
      expect(named('## Trip budget ##\nFlights'), 'Trip budget\nFlights');
      expect(named('Trip budget\n===\n\nFlights'), 'Trip budget\nFlights');
      expect(named('Trip budget\n---\nFlights'), 'Trip budget\nFlights');
      expect(named('# Trip budget'), 'Trip budget\n');
      expect(named('# Trip budget\n\n'), 'Trip budget\n');
    });

    test('leaves a paste that opens with anything else', () {
      for (final text in [
        'Flights and hotels\n# Trip budget',
        '- [ ] Book tickets',
        '```\n# not a heading\n```',
        '#hashtag',
        '#',
        '- item\n---',
        '| a | b |\n| --- | --- |',
        '',
      ]) {
        expect(named(text), isNull, reason: text);
      }
    });

    test('moves the pictures after the heading along with their words', () {
      const image = PasteImage(src: 'https://e.com/trip.png');
      final output = namedByHeading(
        const PasteOutput(
          text: '# Trip\n\n\uFFFC\nAfter',
          images: [PastedImage(8, image)],
        ),
      )!;
      expect(output.text, 'Trip\n\uFFFC\nAfter');
      expect(output.images.single.offset, 5);
      expect(output.text[output.images.single.offset], '\uFFFC');
      expect(
        namedByHeading(
          const PasteOutput(
            text: '# \uFFFC Trip',
            images: [PastedImage(2, image)],
          ),
        ),
        isNull,
      );
    });
  });
}
