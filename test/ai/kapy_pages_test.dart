import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/answer_markdown.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/ai/kapy_pages.dart';
import 'package:kapy_notes/calc/engine.dart';

final _at = DateTime(2026, 12, 28, 12);

KapyMessage _asked(String id, String text) =>
    KapyMessage(id: id, role: KapyRole.user, text: text, at: _at);

KapyMessage _answer(String id, String text) =>
    KapyMessage(id: id, role: KapyRole.assistant, text: text, at: _at);

/// A packing list long enough to be a draft.
String _packing({String title = 'Packing list for Lisbon', String more = ''}) =>
    'Here is your list.\n\n'
    ':::page $title\n'
    '### Clothes\n'
    '- [ ] Light jacket for the evenings by the river\n'
    '- [ ] Two pairs of walking shoes for the hills\n'
    '- [ ] A swimsuit for the beach at Cascais\n'
    '- [ ] Sunscreen, a hat and sunglasses for the long afternoons\n'
    '### Papers\n'
    '- [ ] Passport and the printed boarding passes\n'
    '- [ ] Phone charger and a plug adapter for Portugal\n'
    '- [ ] Travel insurance and the hotel booking$more\n'
    ':::';

AnswerPage _page(String text) =>
    answerBlocks(text).whereType<AnswerPage>().single;

void main() {
  group('ids', () {
    test('a draft gets a short id the model never wrote, in its marker, and '
        'reads back', () {
      final kept = keptDrafts(_packing());
      final page = _page(kept);
      expect(page.id, matches(RegExp(r'^[a-z0-9]{4,8}$')));
      expect(page.title, 'Packing list for Lisbon');
      expect(page.edited, isFalse);
      expect(
        kept.split('\n')[2],
        ':::page Packing list for Lisbon {#${page.id}}',
      );
      expect(kept, startsWith('Here is your list.\n\n'));
      expect(kept, endsWith('\n:::'));

      final drafts = draftsIn([_answer('a1', kept)]);
      expect(drafts.single.id, page.id);
      expect(drafts.single.messageId, 'a1');
      expect(drafts.single.text, startsWith('### Clothes\n'));
      expect(drafts.single.text, endsWith('the hotel booking'));
    });

    test('an id the model wrote itself is not kept', () {
      final kept = keptDrafts(
        _packing(title: 'Packing list for Lisbon {#k7f2 edited}'),
        random: Random(1),
      );
      final page = _page(kept);
      expect(page.id, isNot('k7f2'));
      expect(page.edited, isFalse);
      expect(kept, isNot(contains('k7f2')));
    });

    test('a new id is one no draft in the chat has', () {
      final first = keptDrafts(_packing(), random: Random(7));
      final second = keptDrafts(
        _packing(title: 'Something else'),
        earlier: [_answer('a1', first)],
        random: Random(7),
      );
      expect(_page(second).id, isNot(_page(first).id));
    });

    test('a title on the line under the marker goes onto the marker', () {
      final kept = keptDrafts(
        _packing(
          title: '',
        ).replaceFirst(':::page \n', ':::page\n## Packing list for Lisbon\n'),
      );
      final page = _page(kept);
      expect(page.title, 'Packing list for Lisbon');
      expect(kept, contains(':::page Packing list for Lisbon {#${page.id}}\n'));
      expect(kept, isNot(contains('## Packing list')));
    });

    test('an answer cut off inside its draft closes it', () {
      final cut = _packing().replaceFirst(RegExp(r'\n:::$'), '');
      final kept = keptDrafts(cut);
      expect(kept, endsWith('the hotel booking\n:::'));
      expect(_page(kept).open, isFalse);
    });

    test('a draft inside fenced code is no draft', () {
      final text = '```\n${_packing()}\n```';
      expect(keptDrafts(text), text);
    });
  });

  group('the same id', () {
    test('for the same title, case and spacing aside, and the latest of '
        'several', () {
      final first = keptDrafts(_packing(), random: Random(1));
      final other = keptDrafts(
        _packing(title: 'Something else'),
        earlier: [_answer('a1', first)],
        random: Random(2),
      );
      final earlier = [_answer('a1', first), _answer('a2', other)];
      final again = keptDrafts(
        _packing(title: '  packing LIST   for lisbon '),
        earlier: earlier,
      );
      expect(_page(again).id, _page(first).id);
      expect(
        _page(
          keptDrafts(_packing(title: 'Something  Else'), earlier: earlier),
        ).id,
        _page(other).id,
      );
      expect(
        _page(keptDrafts(_packing(title: 'Packing'), earlier: earlier)).id,
        isNot(anyOf(_page(first).id, _page(other).id)),
      );
    });

    test('for an answer to a request to change it, whatever its title', () {
      final first = keptDrafts(_packing());
      final id = _page(first).id!;
      final changed = keptDrafts(
        _packing(title: 'Lisbon: what to take'),
        earlier: [_answer('a1', first)],
        changing: id,
      );
      expect(_page(changed).id, id);
      expect(_page(changed).title, 'Lisbon: what to take');
    });
  });

  test('versions are the answers carrying the id, oldest first, Try '
      "again's among them, and the latest is the last", () {
    final first = keptDrafts(_packing());
    final id = _page(first).id!;
    final retried = keptDrafts(
      _packing(more: '\n- [ ] Adapter'),
      earlier: [_asked('q1', 'packing list'), _answer('a1', first)],
    );
    final messages = [
      _asked('q1', 'packing list'),
      _answer('a1', first),
      _answer('a2', retried),
      _asked('q2', 'when do I fly?'),
      _answer('a3', 'On Friday.'),
      _asked('q3', draftEditedQuestion('Packing list for Lisbon')),
      _answer(
        'a4',
        editedDraft(latestDraft([_answer('a2', retried)], id)!, '- [ ] Hat'),
      ),
    ];
    final versions = draftVersions(messages, id);
    expect([for (final draft in versions) draft.messageId], ['a1', 'a2', 'a4']);
    expect([for (final draft in versions) draft.edited], [false, false, true]);
    expect(latestDraft(messages, id)!.text, '- [ ] Hat');
    expect(latestDraft(messages, 'nope'), isNull);
  });

  group('the floor', () {
    test('a page under six lines is kept as an ordinary answer, its title '
        'a heading', () {
      const text =
          'Here you go.\n\n:::page Groceries\n'
          '- [ ] Milk, the full cream one from the corner shop down the road\n'
          '- [ ] Bread, the brown loaf with seeds that Asha likes so much\n'
          '- [ ] Eggs, a dozen of the free range ones for the weekend bake\n'
          '- [ ] Rice, five kilos of basmati for the month ahead and guests\n'
          '- [ ] Tea, the strong Assam one for the mornings before work\n'
          ':::';
      expect(text.length, greaterThan(draftMinChars));
      final kept = keptDrafts(text);
      expect(kept, isNot(contains(':::')));
      expect(kept, contains('### Groceries\n- [ ] Milk'));
      expect(answerBlocks(kept).whereType<AnswerPage>(), isEmpty);
    });

    test('so is a page of six lines under 300 characters', () {
      const text =
          ':::page Groceries\n- Milk\n- Bread\n- Eggs\n- Rice\n- Tea\n- Dal\n:::';
      expect(
        keptDrafts(text),
        '### Groceries\n- Milk\n- Bread\n- Eggs\n'
        '- Rice\n- Tea\n- Dal',
      );
    });

    test('six lines and 300 characters make a draft', () {
      expect(_page(keptDrafts(_packing())).id, isNotNull);
    });

    test("an earlier draft's next version keeps its marker, however short", () {
      final first = keptDrafts(_packing());
      final id = _page(first).id!;
      final earlier = [_answer('a1', first)];
      const short = ':::page Packing list for Lisbon\n- [ ] Jacket\n:::';
      expect(_page(keptDrafts(short, earlier: earlier)).id, id);
      expect(
        _page(
          keptDrafts(
            ':::page Shorter\n- [ ] Jacket\n:::',
            earlier: earlier,
            changing: id,
          ),
        ).id,
        id,
      );
    });
  });

  test('a draft holds at most 30,000 characters, and still closes', () {
    final long = [
      for (var i = 0; i < 2000; i++) '- [ ] Item number $i to pack for Lisbon',
    ].join('\n');
    final text = ':::page Long list\n$long\n```\ncode\n:::';
    final kept = keptDrafts(text);
    final draft = draftsIn([_answer('a1', kept)]).single;
    expect(draft.text.length, lessThanOrEqualTo(draftMaxChars));
    expect(_page(kept).open, isFalse);
    expect(kept, endsWith('\n:::'));

    final fenced = keptDrafts(':::page Code\n```\n${'x = 1\n' * 6000}```\n:::');
    final code = _page(fenced).blocks.single as AnswerCode;
    expect(code.open, isFalse);
    expect(_page(fenced).open, isFalse);

    final edited = editedDraft(draft, long * 2);
    expect(
      draftsIn([_answer('a2', edited)]).single.text.length,
      lessThanOrEqualTo(draftMaxChars),
    );
  });

  group('sums', () {
    final engine = CalcEngine();

    test("the app's own total goes into the Total line, in a draft too", () {
      const text =
          'Here it is:\n\n:::calc\nFlights: 12400\nHotel: 18000\n'
          '- **Total**: 99\n:::';
      final kept = keptDrafts(text, calculator: engine);
      final total = kept.split('\n')[5];
      expect(total, startsWith('- Total: '));
      expect(total.replaceAll(RegExp(r'[^\d]'), ''), '30400');
      final calc = answerBlocks(kept).whereType<AnswerCalc>().single;
      expect(calc.total, 'Total');
      expect(calc.lines, hasLength(2));

      final inPage = keptDrafts(
        _packing(more: '\n\n:::calc\nFlights: 12400\nHotel: 18000\nTotal\n:::'),
        calculator: engine,
      );
      expect(
        inPage.split('\n').firstWhere((line) => line.startsWith('Total')),
        matches(RegExp(r'^Total: .*30,?400')),
      );
    });

    test('without a calculator, or lines it cannot add, the line stays', () {
      const text = ':::calc\nFlights: 12400\nTotal\n:::';
      expect(keptDrafts(text), text);
      const words = ':::calc\nSomething\nTotal\n:::';
      expect(keptDrafts(words, calculator: engine), words);
    });
  });

  group('the chat so far', () {
    test('a draft goes without its id, or as a line saying what it was', () {
      final kept = keptDrafts(_packing());
      final id = _page(kept).id!;
      final whole = draftsForModel(kept);
      expect(whole, isNot(contains(id)));
      expect(whole, contains(':::page Packing list for Lisbon\n### Clothes'));
      expect(
        draftsForModel(kept, whole: false),
        'Here is your list.\n\n[Page “Packing list for Lisbon”, 9 lines]',
      );
      expect(draftsForModel('No draft here.', whole: false), 'No draft here.');
    });
  });

  group('earlier in this chat', () {
    List<KapyMessage> chat(int turns) => [
      for (var i = 0; i < turns; i++) ...[
        _asked('q$i', i == 2 ? 'What did the plumber quote?' : 'Question $i'),
        _answer(
          'a$i',
          i == 2
              ? 'The plumber quoted 4,500 for the leak.'
              : i == 5
              ? 'The plumber is coming on Monday.'
              : 'Answer $i',
        ),
      ],
    ];

    test('only when the chat is longer than what goes as the chat so far', () {
      final earlier = chat(4);
      expect(earlierPicks(earlier, earlier, 'plumber'), isEmpty);
    });

    test('messages that hold the words, not those already going, the most '
        'words first, then the latest, at most four, in order', () {
      final earlier = chat(12);
      final history = earlier.sublist(earlier.length - 8);
      expect(
        [
          for (final message in earlierPicks(
            earlier,
            history,
            'What did the plumber quote for the leak?',
          ))
            message.id,
        ],
        ['q2', 'a2', 'a5'],
      );
      final many = [
        for (var i = 0; i < 10; i++) _answer('m$i', 'plumber $i'),
        _answer('best', 'plumber leak quote'),
        ...history,
      ];
      expect(
        [
          for (final message in earlierPicks(
            many,
            history,
            'plumber leak quote',
          ))
            message.id,
        ],
        ['m7', 'm8', 'm9', 'best'],
      );
      expect(earlierPicks(earlier, history, 'the and of'), isEmpty);
      expect(
        earlierPicks(earlier, [...history, earlier[4], earlier[5]], 'plumber'),
        [earlier[11]],
      );
    });

    test('each cut to 1,500 characters, through what goes to a model, an '
        'old draft as a line', () {
      final draft = keptDrafts(_packing());
      final picks = [
        _asked('q1', 'packing for Lisbon'),
        _answer('a1', draft),
        _answer('a2', 'Lisbon ${'very long ' * 400}'),
        _answer('a3', 'See [the trip](kapy:note/note-7f3a) for Lisbon.'),
      ];
      final note = earlierNote(
        picks,
        (text) => text.replaceAll('kapy:note/note-7f3a', 'x'),
      );
      final parts = note.split('\n\n');
      expect(parts.first, 'The person asked:\npacking for Lisbon');
      expect(note, contains('Kapy AI answered:\nHere is your list.'));
      expect(note, contains('[Page “Packing list for Lisbon”, 9 lines]'));
      expect(note, isNot(contains(_page(draft).id!)));
      expect(note, isNot(contains('note-7f3a')));
      final long = parts.firstWhere((part) => part.contains('very long'));
      expect(long.length, 'Kapy AI answered:\n'.length + earlierChars);
    });
  });

  group('what a card says', () {
    List<AnswerBlock> blocks(String body) =>
        _page(':::page Draft {#k7f2}\n$body\n:::').blocks;

    test('a draft of to-dos and a table, by what it holds', () {
      final packing = _page(keptDrafts(_packing()));
      expect(draftSize(packing.blocks), '7 to-dos');
      expect(draftKind(packing.blocks), KapyDraftKind.checklist);
      final mixed = blocks(
        '### Friday\n- [ ] Land at 11:40\n- [ ] Check in\n'
        '### Costs\n| Item | Cost |\n|---|---|\n| Flights | €412 |',
      );
      expect(draftSize(mixed), '2 to-dos and a table');
      expect(draftKind(mixed), KapyDraftKind.document);
      expect(draftSize(blocks('- [ ] One')), '1 to-do');
    });

    test('a table alone, code and words each read as what they are', () {
      final table = blocks('| A | B |\n|---|---|\n| 1 | 2 |\n| 3 | 4 |');
      expect(draftKind(table), KapyDraftKind.table);
      expect(draftSize(table), 'a table');
      final code = blocks('Run it:\n\n```\na = 1\nb = 2\nprint(a + b)\n```');
      expect(draftKind(code), KapyDraftKind.code);
      expect(draftSize(code), '3 lines of code');
      final letter = blocks('Dear Mr. Kulkarni,\n\nThe tap still leaks.');
      expect(draftKind(letter), KapyDraftKind.document);
      expect(draftSize(letter), '7 words');
      final many = blocks(
        '- [ ] a\n- b\n| A | B |\n|---|---|\n| 1 | 2 |\n'
        ':::calc\nFlights: 412\nTotal\n:::\n![receipt](kapy:m1)',
      );
      expect(draftSize(many), '1 to-do, 1 item and a table');
    });

    test('lines so far count what a draft holds as it is written', () {
      final page = answerBlocks(
        ':::page Packing list\n### Clothes\n- [ ] Jacket\n- [ ] Shoes\n- [ ] Ha',
        streaming: true,
      ).whereType<AnswerPage>().single;
      // The heading, two to-dos and the one on its way, as far as it goes.
      expect(draftLineCount(page.blocks), 4);
      expect(draftLineCount(const []), 0);
    });

    test('the draft an answer still being written holds', () {
      expect(draftBeingWritten('Here it is.\n\n:::page Packing li'), isNull);
      expect(draftBeingWritten('No draft here.\n'), isNull);
      final page = draftBeingWritten(
        'Here it is.\n\n:::page Packing list\n### Clothes\n- [ ] Jac',
      );
      expect(page?.title, 'Packing list');
      expect(page?.text, '### Clothes\n- [ ] Jac');
    });
  });

  group('a change by hand', () {
    test('is told by its question and the edited draft that follows it', () {
      final kept = _answer('a1', keptDrafts(_packing()));
      final draft = draftsIn([kept]).single;
      final edited = _answer('a2', editedDraft(draft, '- [ ] Umbrella'));
      final question = _asked('q2', draftEditedQuestion(draft.title));
      expect(draftEditedIn(question, edited)?.messageId, 'a2');
      expect(draftEditedIn(question, null), isNull);
      expect(draftEditedIn(question, kept), isNull);
      expect(draftEditedIn(_asked('q3', 'Shorter'), edited), isNull);
      expect(draftEditedIn(edited, edited), isNull);
    });
  });

  group('marker lines', () {
    test('a search or a lookup reads a draft by its title, without its '
        'marks or its id', () {
      final kept = keptDrafts(_packing());
      expect(kept, contains('{#'));
      final words = withoutDraftMarks(kept);
      expect(words, isNot(contains(':::')));
      expect(words, isNot(contains('{#')));
      expect(words, contains('Packing list for Lisbon\n### Clothes'));
      expect(words, contains('Here is your list.'));
      expect(words, endsWith('Travel insurance and the hotel booking'));
    });

    test('charts and sums lose their marks, other words stay as they are', () {
      const text =
          ':::chart bar Spending\n| Month | € |\n|---|---|\n| Jan | 4 |\n:::\n'
          ':::calc\nFlights: 412\nTotal\n:::\n'
          ':::note not ours\nA line in `code`:\n```\n:::page Not one\n```';
      final words = withoutDraftMarks(text);
      expect(words, isNot(contains(':::chart')));
      expect(words, isNot(contains(':::calc')));
      expect(words, contains(':::note not ours'));
      expect(words, contains(':::page Not one'));
      expect(withoutDraftMarks('Just words.'), 'Just words.');
    });
  });
}
