import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/answer_calc.dart';
import 'package:kapy_notes/ai/answer_markdown.dart';
import 'package:kapy_notes/calc/engine.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';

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
      AnswerPage() ||
      AnswerChart() ||
      AnswerCalc() ||
      AnswerDiagram() ||
      AnswerPicture() => shown(answerBasicBlocks(block)),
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

  group('a rich answer', () {
    test('a draft: its title, the id the app gave it, and what it holds', () {
      final blocks = answerBlocks(
        'Here is the list.\n\n'
        ':::page Packing list for Lisbon {#k7f2}\n'
        '### Clothes\n- [ ] Light jacket\n- [x] Passport\n:::\n',
      );
      expect(blocks, [
        const AnswerParagraph('Here is the list.'),
        const AnswerPage('Packing list for Lisbon', [
          AnswerHeading(3, 'Clothes'),
          AnswerItem('Light jacket', done: false),
          AnswerItem('Passport', done: true),
        ], id: 'k7f2'),
      ]);
      final edited = answerBlocks(
        ':::page Letter {#k7f2 edited}\nDear Sir\n:::',
      );
      expect(
        edited.single,
        isA<AnswerPage>().having((page) => page.edited, 'edited', isTrue),
      );
    });

    test('a title on the line after the mark is still its title', () {
      expect(answerBlocks(':::page\n## Trip plan\nDay 1: Alfama\n:::'), [
        const AnswerPage('Trip plan', [AnswerParagraph('Day 1: Alfama')]),
      ]);
    });

    test(
      'a draft that never closed is open, and closes when the answer stops',
      () {
        const text = ':::page Plan\n- [ ] Book\n- [ ] Pa';
        expect(
          answerBlocks(text).single,
          isA<AnswerPage>().having((page) => page.open, 'open', isTrue),
        );
        expect(finishedAnswer(text), ':::page Plan\n- [ ] Book\n- [ ] Pa\n:::');
        expect(
          finishedAnswer(':::page Plan\n```\ncode'),
          ':::page Plan\n```\ncode\n```\n:::',
        );
      },
    );

    test('a chart reads its labels and numbers, with or without a rule', () {
      expect(
        answerBlocks(
          ':::chart bar Spending by month\n| Month | Spent |\n|---|---|\n'
          '| Aug | 41,200 |\n| Sep | ₹38,900 |\n| Oct | 52300 |\n:::',
        ),
        [
          const AnswerChart(
            AnswerChartKind.bar,
            'Spending by month',
            ['Aug', 'Sep', 'Oct'],
            [41200, 38900, 52300],
            header: ['Month', 'Spent'],
            written: ['41,200', '₹38,900', '52300'],
          ),
        ],
      );
      expect(
        answerBlocks(
          ':::chart pie\nWhere it went\nFood | 40%\nRent | 60%\n:::',
        ),
        [
          const AnswerChart(
            AnswerChartKind.pie,
            'Where it went',
            ['Food', 'Rent'],
            [40, 60],
            written: ['40%', '60%'],
          ),
        ],
      );
    });

    test('a chart that is not numbers is its table', () {
      final blocks = answerBlocks(
        ':::chart line Flats\n| Flat | Rent |\n|---|---|\n| HSR | about 38k |\n:::',
      );
      expect(blocks.first, const AnswerParagraph('Flats'));
      expect(blocks.last, isA<AnswerTable>());
      expect(shown(blocks), ['Flats', 'Flat', 'Rent', 'HSR', 'about 38k']);
    });

    test('a sum: its lines, its total line, and the total the app works out', () {
      final calc =
          answerBlocks(
                ':::calc\nFlights: ₹12,400\n- Hotel: 18000\nNote\nTotal: ₹99\n:::',
              ).single
              as AnswerCalc;
      expect(calc.lines, const [
        AnswerCalcLine('Flights', '₹12,400'),
        AnswerCalcLine('Hotel', '18000'),
        AnswerCalcLine('Note', null),
      ]);
      expect(calc.total, 'Total');
      final engine = CalcEngine();
      expect(
        answerCalcTotal(
          const AnswerCalc([
            AnswerCalcLine('Flights', '12400'),
            AnswerCalcLine('Hotel', '18000'),
          ]),
          engine,
        ),
        isNotNull,
      );
      expect(
        answerCalcTotal(
          const AnswerCalc([
            AnswerCalcLine('Flights', '12400'),
            AnswerCalcLine('Hotel', '18000'),
          ]),
          engine,
        )!.replaceAll(RegExp(r'[^\d]'), ''),
        '30400',
      );
      expect(
        answerCalcTotal(
          const AnswerCalc([AnswerCalcLine('Note', null)]),
          engine,
        ),
        isNull,
      );
      final hindi =
          answerBlocks(
                ':::calc\nब्रॉडबैंड: 849\nक्रेडिट कार्ड: 14300\nTotal\n:::',
              ).single
              as AnswerCalc;
      expect(hindi.lines, hasLength(2));
      expect(
        answerCalcTotal(hindi, engine)!.replaceAll(RegExp(r'[^\d]'), ''),
        '15149',
      );
    });

    test('a diagram: arrows, words on them, and a chain as two', () {
      expect(
        answerBlocks(
          ':::diagram\nMe -> Arjun: reports\n- Airport -> Alameda -> Chiado: walk\n:::',
        ),
        [
          const AnswerDiagram([
            AnswerLink('Me', 'Arjun', 'reports'),
            AnswerLink('Airport', 'Alameda'),
            AnswerLink('Alameda', 'Chiado', 'walk'),
          ]),
        ],
      );
      expect(
        answerBlocks(
          ':::diagram\nRossio: 9:11 AM\n- Sintra: 9:50 AM\nRossio -> Sintra\n'
          'Nowhere: dropped\n:::',
        ),
        [
          const AnswerDiagram(
            [AnswerLink('Rossio', 'Sintra')],
            notes: {'Rossio': '9:11 AM', 'Sintra': '9:50 AM'},
          ),
        ],
      );
      expect(
        answerBasicBlocks(
          const AnswerDiagram(
            [AnswerLink('Rossio', 'Sintra')],
            notes: {'Rossio': '9:11 AM'},
          ),
        ),
        [
          const AnswerItem('Rossio: 9:11 AM'),
          const AnswerItem('Rossio → Sintra'),
        ],
      );
      expect(answerBlocks(':::diagram\nno arrows here\n:::'), [
        const AnswerParagraph('no arrows here'),
      ]);
    });

    test(
      "the person's own picture by its handle, and any other picture as its words",
      () {
        expect(answerBlocks('![the receipt](kapy:m2)'), [
          const AnswerPicture('the receipt', 'm2'),
        ]);
        expect(answerBlocks('See ![a cat](https://e.com/cat.png) here'), [
          const AnswerParagraph('See a cat here'),
        ]);
        expect(answerBlocks('![a cat](https://e.com/cat.png)'), [
          const AnswerParagraph('a cat'),
        ]);
      },
    );

    test(
      'blocks sit in a draft, pages never nest, and code is never a block',
      () {
        final page =
            answerBlocks(
                  ':::page Trip\n:::calc\nA: 1\nTotal\n:::\n:::page Inner\nx\n:::\n```\n:::\n```\nend\n:::',
                ).single
                as AnswerPage;
        expect(page.open, isFalse);
        expect(page.blocks[0], isA<AnswerCalc>());
        expect(page.blocks[1], const AnswerParagraph('x'));
        expect(page.blocks[2], const AnswerCode(':::'));
        expect(page.blocks[3], const AnswerParagraph('end'));
      },
    );

    test('any other kind of ::: is words, as in apps before 1.41.0', () {
      expect(answerBlocks(':::note Hi\ntext\n:::'), [
        const AnswerParagraph(':::note Hi\ntext\n:::'),
      ]);
    });

    test('while streaming, a mark waits for its line to end', () {
      expect(answerBlocks('Here.\n:::pa', streaming: true), [
        const AnswerParagraph('Here.'),
      ]);
      expect(answerBlocks('Here.\n:::page Packing list', streaming: true), [
        const AnswerParagraph('Here.'),
      ]);
      expect(
        answerBlocks('Here.\n:::page Packing list\n', streaming: true).last,
        const AnswerPage('Packing list', [], open: true),
      );
    });

    test('as plain text, a draft is its title and lines', () {
      expect(
        answerPlainText(
          ':::page Plan\n- [ ] Book\n:::\n:::chart bar Spend\n| Aug | 41200 |\n:::',
        ),
        'Plan\n☐ Book\nSpend\nAug\t41200',
      );
    });
  });

  group('an answer stopped part way draws as finished', () {
    test('in the middle of bold, its mark closes', () {
      expect(finishedAnswer('Pay **Ma'), 'Pay **Ma**');
      expect(answerBlocks(finishedAnswer('Pay **Ma')), [
        const AnswerParagraph('Pay **Ma**'),
      ]);
      expect(finishedAnswer('Pay *the* **'), 'Pay *the*');
      expect(finishedAnswer('Run `npm i'), 'Run `npm i`');
      expect(finishedAnswer('A ~~gone and _quiet'), 'A ~~gone and _quiet_~~');
      expect(finishedAnswer('use file_name'), 'use file_name');
    });

    test('a link cut in its address keeps its words', () {
      expect(finishedAnswer('See [the sheet](https://exa'), 'See the sheet');
      expect(finishedAnswer('See [the **sheet'), 'See [the **sheet**');
    });

    test('in a list, a bare mark goes and the last item closes', () {
      expect(
        finishedAnswer('Pack:\n- rain jacket\n- '),
        'Pack:\n- rain jacket',
      );
      expect(
        finishedAnswer('Pack:\n- rain jacket\n2.'),
        'Pack:\n- rain jacket',
      );
      expect(answerBlocks(finishedAnswer('Pack:\n- rain jacket\n- **adap')), [
        const AnswerParagraph('Pack:'),
        const AnswerItem('rain jacket'),
        const AnswerItem('**adap**'),
      ]);
      expect(finishedAnswer('Words\n## '), 'Words');
    });

    test('in a code block, the code stays and the block closes', () {
      expect(answerBlocks(finishedAnswer('Run:\n```sh\nnpm i\nnpm t')), [
        const AnswerParagraph('Run:'),
        const AnswerCode('npm i\nnpm t', language: 'sh'),
      ]);
      expect(answerBlocks(finishedAnswer('Run:\n```sh\nnpm i\n``')), [
        const AnswerParagraph('Run:'),
        const AnswerCode('npm i', language: 'sh'),
      ]);
      expect(finishedAnswer('Run:\n```sh'), 'Run:');
      expect(finishedAnswer('Run:\n~~~\nls\n'), 'Run:\n~~~\nls\n~~~');
    });

    test('in a table, a half row goes, and a table with no rule goes', () {
      const table = '| A | B |\n|---|---|\n| 1 | 2 |';
      expect(finishedAnswer('$table\n| 3 | 4'), table);
      expect(
        answerBlocks(finishedAnswer('$table\n| 3 | 4')),
        answerBlocks(table),
      );
      expect(finishedAnswer('Costs:\n| A | B |\n| -'), 'Costs:');
      expect(finishedAnswer('Costs:\n| A | B |'), 'Costs:');
      expect(
        finishedAnswer('Costs:\n| A | B |\n|---|---|'),
        'Costs:\n| A | B |\n|---|---|',
      );
      expect(finishedAnswer('| A | **B'), '');
    });

    test('an answer shows, copies and saves as finished only when it never '
        'finished', () {
      KapyMessage answer(KapyEnd? end) => KapyMessage(
        id: 'a',
        role: KapyRole.assistant,
        text: 'Pay **Ma',
        at: DateTime(2026, 12, 5),
        end: end,
      );
      expect(answer(null).shown, 'Pay **Ma');
      expect(answer(KapyEnd.stopped).shown, 'Pay **Ma**');
      expect(answer(KapyEnd.cut).shown, 'Pay **Ma**');
    });

    test('what came before is kept as it came', () {
      const before = '# Plan\n\n- **one**\n\n```\ncode\n```\n\n> said';
      expect(finishedAnswer(before), before);
      expect(finishedAnswer('$before\n\nAnd **mo'), '$before\n\nAnd **mo**');
    });
  });
}
