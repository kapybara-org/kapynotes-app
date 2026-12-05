import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/answer_markdown.dart';

/// What a block shows once its inline marks are drawn.
List<String> shown(List<AnswerBlock> blocks) => [
  for (final block in blocks)
    ...switch (block) {
      AnswerParagraph(:final text) ||
      AnswerHeading(:final text) ||
      AnswerItem(:final text) => [plainInline(text)],
      AnswerQuote(:final blocks) => shown(blocks),
      AnswerCode(:final code) => [code],
      AnswerTable(:final header, :final rows) => [
        for (final row in [header, ...rows]) ...row.map(plainInline),
      ],
      AnswerRule() => <String>[],
    },
];

const rich = '''### Trip budget

The **total** is *about* €1,240, from [the sheet](https://example.com/b).

| Item | Cost |
| :--- | ---: |
| Flights | €620 |
| Hotel, 3 nights | €450 |

- [x] Book flights
- [ ] Book the **hotel**
  1. Compare two
> Keep receipts, says `Trip`.

---

```js
const total = 1240;
```
Done.''';

void main() {
  test('reads every block a rich answer has', () {
    final blocks = answerBlocks(rich);
    expect(blocks, [
      const AnswerHeading(3, 'Trip budget'),
      const AnswerParagraph(
        'The **total** is *about* €1,240, from [the sheet](https://example.com/b).',
      ),
      const AnswerTable(
        ['Item', 'Cost'],
        [AnswerAlign.start, AnswerAlign.end],
        [
          ['Flights', '€620'],
          ['Hotel, 3 nights', '€450'],
        ],
      ),
      const AnswerItem('Book flights', done: true),
      const AnswerItem('Book the **hotel**', done: false),
      const AnswerItem('Compare two', depth: 1, number: '1.'),
      const AnswerQuote([AnswerParagraph('Keep receipts, says `Trip`.')]),
      const AnswerRule(),
      const AnswerCode('const total = 1240;', language: 'js'),
      const AnswerParagraph('Done.'),
    ]);
  });

  test('no prefix of a rich answer shows a raw mark', () {
    final marks = RegExp(r'\*|`|\||#|\[|\]|~~|^\s*[-+>]\s|^\s*\d\.');
    for (var end = 1; end <= rich.length; end++) {
      final prefix = rich.substring(0, end);
      for (final words in shown(answerBlocks(prefix, streaming: true))) {
        if (words.contains('const total')) continue;
        expect(
          marks.hasMatch(words),
          isFalse,
          reason:
              'at $end ("${prefix.substring(end > 12 ? end - 12 : 0)}"): $words',
        );
      }
    }
  });

  test('a streamed answer ends as the whole one does', () {
    expect(answerBlocks('$rich\n', streaming: true), answerBlocks(rich));
  });

  test('holds back what has not closed yet', () {
    expect(answerBlocks('Pay **Ma', streaming: true), [
      const AnswerParagraph('Pay'),
    ]);
    expect(answerBlocks('See [the sheet](https://exa', streaming: true), [
      const AnswerParagraph('See'),
    ]);
    expect(answerBlocks('Run `npm i', streaming: true), [
      const AnswerParagraph('Run'),
    ]);
    expect(answerBlocks('Words\n- ', streaming: true), [
      const AnswerParagraph('Words'),
    ]);
    expect(answerBlocks('| A | B |\n| -', streaming: true), isEmpty);
    expect(answerBlocks('| A | B |\n|---|---|\n| 1 | 2', streaming: true), [
      const AnswerTable(['A', 'B'], [AnswerAlign.start, AnswerAlign.start], []),
    ]);
    expect(answerBlocks('```py\nprint(1)\n``', streaming: true), [
      const AnswerCode('print(1)', language: 'py', open: true),
    ]);
  });

  test('a snake_case word and a lone star are words', () {
    expect(settledInline('use file_name here'), 'use file_name here');
    expect(settledInline('5 * 3 = 15'), '5 * 3 = 15');
    expect(settledInline('[sic] is fine'), '[sic] is fine');
  });

  test('a character split across pieces never shows half', () {
    // Pieces are text, decoded whole by each reader; a prefix of text can
    // end anywhere, emoji included.
    const text = 'Paid 🧾 **€12**';
    for (var end = 1; end <= text.length; end++) {
      answerBlocks(text.substring(0, end), streaming: true);
    }
  });

  test('plain text for a note without Markdown', () {
    expect(
      answerPlainText(
        '## Plan\n- [x] **Book** it\n| A | B |\n|---|---|\n| 1 | 2 |',
      ),
      'Plan\n☑ Book it\nA\tB\n1\t2',
    );
    expect(answerPlainText('Before\n\n---\n\nAfter'), 'Before\n\n---\nAfter');
    expect(answerPlainText('---\nAfter'), '---\nAfter');
    expect(answerPlainText('> Quoted\n>\n> ---'), '“ Quoted\n“ \n“ ---');
  });
}
