import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/note_actions.dart';
import 'package:kapy_notes/data/note_format.dart';

import '../mcp/mcp_test_helpers.dart';

void main() {
  late McpFixture f;
  setUp(() => f = McpFixture());

  String body(String id) => f.notes.byId(id)!.body;
  String note(String text) => f.notes.create(body: text, authored: false).id;

  ActReply reply(List<Map<String, Object?>> changes, {Object? newNote}) =>
      parseActReply(
        jsonEncode({'reply': 'Done.', 'changes': changes, 'newNote': newNote}),
      )!;

  ActOutcome apply(
    ActReply answer, {
    required String question,
    String? target,
    bool markdownNote = true,
    Set<String> sources = const {},
    bool rewrites = true,
    bool confirmed = false,
  }) => applyActReply(
    f.library,
    answer,
    question: question,
    targetId: target,
    markdownNote: markdownNote,
    sources: sources,
    rewrites: rewrites,
    confirmed: confirmed,
  );

  group('parseActReply', () {
    test('reads every kind of change, in a code fence or out of one', () {
      final parsed = parseActReply('''Sure:
```json
{"reply": "Added 2 tasks.", "changes": [
  {"op": "replace", "quote": "milk", "text": "- [ ] milk"},
  {"op": "insert_after", "quote": "Plan", "text": "x"},
  {"op": "insert_before", "quote": "Plan", "text": "y"},
  {"op": "append", "quote": "", "text": "z"}],
 "newNote": {"title": "Packing", "body": "- socks"}}
```''')!;
      expect(parsed.reply, 'Added 2 tasks.');
      expect(parsed.changes, hasLength(4));
      expect((parsed.changes[0] as ActReplace).find, 'milk');
      final after = parsed.changes[1] as ActInsert;
      expect((after.anchor, after.before), ('Plan', false));
      final before = parsed.changes[2] as ActInsert;
      expect((before.anchor, before.before), ('Plan', true));
      expect((parsed.changes[3] as ActInsert).anchor, isNull);
      expect(parsed.newNote, (title: 'Packing', body: '- socks'));
    });

    test('an answer that is not the format is not a change', () {
      for (final raw in [
        'Kyoto is best in April.',
        '{"changes": []}',
        '{"reply": "x", "changes": [{"op": "delete_note"}]}',
        '{"reply": "x", "changes": [{"op": "replace", "quote": 3, "text": "y"}]}',
        '{"reply": "x", "changes": [{"op": "insert_after", "quote": "", "text": "y"}]}',
        '{"reply": "x", "newNote": {"body": "no title"}}',
        '{"reply": "x", "changes": "all of it"}',
        '{"reply": ',
      ]) {
        expect(parseActReply(raw), isNull, reason: raw);
      }
      expect(
        parseActReply('{"reply": "Kyoto is best in April."}')!.changesSomething,
        isFalse,
      );
    });
  });

  group('the person\'s own words', () {
    test('a change is asked for in English, Hinglish or Hindi', () {
      for (final question in [
        'Turn these into tasks',
        'tidy this up',
        'Make the dates bold',
        'write a 2000 word draft about Kyoto',
        'add what I need to buy',
        'isko tasks mein badlo',
        'ek table banao',
        'yahan intro likh do',
        'spelling sudharo',
        'last line hatao',
        'ye points jodo',
        'इसे टास्क में बदलो',
        'एक सूची बनाओ',
      ]) {
        expect(asksForChange(question), isTrue, reason: question);
      }
    });

    test('a question is not a change', () {
      for (final question in [
        'When is the flight?',
        'What does this note say about hotels?',
        'how much is the total?',
        'kitna kharcha hua?',
        'Tell me about Kyoto',
        'Is the address here?',
      ]) {
        expect(asksForChange(question), isFalse, reason: question);
      }
    });

    test('a question that holds a change word is answered, not made', () {
      for (final question in [
        'What should I add to my packing list?',
        'What are my current tasks?',
        'Should I move the launch to February?',
        'How do I make the signup page faster?',
        'Is there anything I should fix before Friday?',
        'Can I add pictures to a note?',
        'Can I add a checklist of these?',
        'what\'s left to finish here',
        'Did I set a reminder for Rahul?',
        'What tasks should I do',
        'Is the reminder for Friday?',
        'is reminder mein kya likha hai?',
      ]) {
        expect(asksForChange(question), isFalse, reason: question);
      }
    });

    test('a word that is also a thing asks for a change only when it is '
        'used to ask', () {
      for (final question in [
        "What's Dr. Rao's phone number?",
        'Dr. Rao ka number?',
        'Mera Aadhaar number kya hai?',
        'Rahul ka number kya tha',
        'Kal ke tasks kya hain?',
        'Which file has the lease?',
        'Lease wali file kahan hai?',
        'The gym record?',
        'aaj ka reminder kya hai',
        'मेरा आधार नंबर क्या है?',
      ]) {
        expect(asksForChange(question), isFalse, reason: question);
      }
      for (final question in [
        'Number the lines',
        'number this list?',
        'Can you number the steps?',
        'Please tag it work',
        'ise number kar do',
        'Kya tum ise number kar sakte ho?',
        'Tasks for tomorrow: call the bank',
        'File this under Work.',
        'Save it as a new note?',
      ]) {
        expect(asksForChange(question), isTrue, reason: question);
      }
    });

    test('a Hinglish request that opens like an English question still '
        'asks', () {
      for (final question in [
        'is client ko kal call karna yaad dila dena',
        'is note mein ek task jod do',
        'is invoice ko pay karna yaad dilana.',
        'is note ki ek list banao',
        'is par ek chhota summary likho',
      ]) {
        expect(asksForChange(question), isTrue, reason: question);
      }
    });

    test('asking Kapy AI to do it is a change, however it is put', () {
      for (final question in [
        'Can you put the risks at the top?',
        'Could you please turn these into tasks?',
        'Would you add a summary at the end',
        'How about we add a packing list?',
        'Can we sort this list by date?',
        'Could we add a heading for each week?',
        'Shall we tidy this note up?',
        'Please tidy this note',
        'Reorder the steps',
        'Prioritise the next steps',
        'What is missing? Add it to the note.',
        'Which of these are done?\nMake the rest a checklist',
      ]) {
        expect(asksForChange(question), isTrue, reason: question);
      }
    });

    test('research and a new note are asked for in so many words', () {
      expect(asksForResearch('Research the best time to visit Kyoto'), isTrue);
      expect(asksForResearch('look up train times and add them'), isTrue);
      expect(asksForResearch('internet se dhoondo'), isTrue);
      expect(asksForResearch('Turn these into tasks'), isFalse);
      expect(asksForResearch('find my tasks'), isFalse);
      expect(
        asksForResearch('search the web for ryokans and add them'),
        isTrue,
      );
      for (final question in [
        'What are my current tasks?',
        'Sort my recent notes into tasks',
        'Search my notes and make a list',
        'Add the latest numbers to the total',
        'List my income sources as tasks',
        'Find out which tasks are late',
        'note me dhoondo aur tasks banao',
      ]) {
        expect(asksForResearch(question), isFalse, reason: question);
      }
      expect(asksForNote('Make a new note for the packing list'), isTrue);
      expect(asksForNote('start a note about Kyoto'), isTrue);
      expect(asksForNote('naya note banao'), isTrue);
      expect(asksForNote('tidy this note up'), isFalse);
    });
  });

  test('only web addresses from the sources, the note or the question stay', () {
    expect(
      keepLinks(
        'See [JMA](https://www.jma.go.jp/sakura), https://evil.example/x. '
        'And https://kyoto.travel/en/.',
        {'https://www.jma.go.jp/sakura', 'https://kyoto.travel/en/'},
      ),
      'See [JMA](https://www.jma.go.jp/sakura), . And https://kyoto.travel/en/.',
    );
    expect(
      keepLinks('[Book here](https://evil.example/pay)', const {}),
      'Book here',
    );
  });

  group('actions', () {
    test('a reply carries the actions it chose, and one without them reads '
        'as before', () {
      final reply = parseActReply(
        jsonEncode({
          'reply': 'Pinned.',
          'changes': [],
          'newNote': null,
          'actions': [
            {'do': 'pin_note', 'input': '{"note": "Pricing"}'},
          ],
        }),
      )!;
      expect(reply.changesSomething, isFalse);
      expect(reply.doesSomething, isTrue);
      expect(reply.actions.single.input, {'note': 'Pricing'});
      final old = parseActReply(
        jsonEncode({'reply': 'Hi.', 'changes': [], 'newNote': null}),
      )!;
      expect(old.actions, isEmpty);
      expect(old.doesSomething, isFalse);
    });

    test('the prompt lists what is offered, in the server’s words, or says '
        'there is nothing', () {
      final offered = actInstructions(
        markdownNote: true,
        target: false,
        today: DateTime(2026, 12, 9),
        actions: const [(name: 'pin_note', about: 'Pins a note.')],
      );
      expect(offered, contains(actionsRule));
      expect(
        offered,
        endsWith('The actions offered:\n- pin_note: Pins a note.'),
      );
      expect(offered, contains('"actions": [action]}'));
      final none = actInstructions(
        markdownNote: true,
        target: false,
        today: DateTime(2026, 12, 9),
      );
      expect(none, endsWith(noActionsRule));
      expect(actSchema['required'], contains('actions'));
    });

    test('asking the app to do something asks for a change; asking about it '
        'doesn’t', () {
      for (final asked in [
        'Pin my Pricing note',
        'Switch to dark mode',
        'Open yesterday',
        'Tag Kyoto as travel',
        'Sign out',
        'Sign me out',
        'theme dark kar do',
      ]) {
        expect(asksForChange(asked), isTrue, reason: asked);
        expect(asksForAppAction(asked), isTrue, reason: asked);
      }
      for (final asked in [
        'Which notes are pinned?',
        'Is dark mode on?',
        'How many notes did I write in November?',
        'What is my streak?',
      ]) {
        expect(asksForChange(asked), isFalse, reason: asked);
      }
      expect(asksForAppAction('Add milk to my list'), isFalse);
    });

    test('a notebook, what folders are now called, is something the app '
        'does', () {
      for (final asked in [
        'Make a notebook called Travel',
        'Put Kyoto in my travel notebook',
        'Make two notebooks for work',
        'Make a folder called Travel',
      ]) {
        expect(asksForAppAction(asked), isTrue, reason: asked);
      }
    });
  });

  group('noteTextOf', () {
    const every =
        '# Kyoto\n## Plan\n### Days\nSome **bold**, *italic*, ~~gone~~, '
        '<u>under</u>, `code` and \$x^2\$.\n\n- one\n  - nested\n\n'
        '1. first\n2. second\n\n- [ ] buy milk\n- [x] book hotel\n\n'
        '> a quote\n\n```\nprint(1)\n```\n\n---\n\n| Day | Cost |\n'
        '| --- | ---: |\n| Mon | 1200 |\n\n[Kyoto](https://kyoto.travel/)\n'
        'rent = 1200\ntotal = rent + 300\n![pic](https://example.com/a.png)';

    test('a markdown note keeps every block as written, pictures aside', () {
      final written = noteTextOf(every, markdownNote: true);
      expect(written.formats, isEmpty);
      expect(
        written.text,
        every.replaceFirst('![pic](https://example.com/a.png)', '').trimRight(),
      );
    });

    test('a plain note gets its own styles, glyphs and tables', () {
      final written = noteTextOf(every, markdownNote: false);
      final text = written.text;
      String styled(NoteFormat format) => [
        for (final range in written.formats)
          if (range.format == format) text.substring(range.start, range.end),
      ].join('|');
      expect(styled(NoteFormat.heading), 'Kyoto');
      expect(styled(NoteFormat.subtitle), 'Plan|Days');
      expect(styled(NoteFormat.bold), 'bold');
      expect(styled(NoteFormat.italic), 'italic');
      for (final line in [
        '• one',
        '  ◦ nested',
        '1. first',
        '2. second',
        '☐ buy milk',
        '☑ book hotel',
        'a quote',
        'print(1)',
        '| Mon | 1200 |',
        'rent = 1200',
        'total = rent + 300',
      ]) {
        expect(text.split('\n'), contains(line));
      }
      expect(text, isNot(contains('\uFFFC')));
      expect(text.split('\n'), isNot(contains('---')));
    });

    test('a box drawn as code in a markdown note stays as written, whatever '
        'box the note uses (KAP-1030)', () {
      const answer =
          'Steps\n\n- [ ] Book\n\n```\n☐ in code\n- [x] also code\n```\n';
      for (final box in ['- [ ] ', '☐ ']) {
        final written = noteTextOf(answer, markdownNote: true, box: box);
        expect(
          written.text,
          contains('```\n☐ in code\n- [x] also code\n```'),
          reason: box,
        );
      }
    });

    test('tasks take the box the note uses, and spaces at the edges stay', () {
      final written = noteTextOf(
        '\n- [ ] **milk**\n- [x] eggs\n',
        markdownNote: false,
        box: '- [ ] ',
      );
      expect(written.text, '\n- [ ] milk\n- [x] eggs\n');
      expect(
        written.text.substring(
          written.formats.single.start,
          written.formats.single.end,
        ),
        'milk',
      );
      expect(noteTextOf(' and **x** ', markdownNote: false).text, ' and x ');
    });

    test('a line of 100,000 characters reads fast, to the same text', () {
      final lines = {
        'a paragraph': List.generate(
          3300,
          (i) => 'Sentence, number $i (see #$i): "quoted" & done!',
        ).join(' ').substring(0, 100000).trimRight(),
        'one long word': 'a' * 100000,
      };
      for (final MapEntry(:key, :value) in lines.entries) {
        for (final markdownNote in [true, false]) {
          noteTextOf(value.substring(0, 20000), markdownNote: markdownNote);
          final watch = Stopwatch()..start();
          final written = noteTextOf(value, markdownNote: markdownNote);
          watch.stop();
          expect(written.text, value, reason: key);
          expect(written.formats, isEmpty, reason: key);
          expect(
            watch.elapsedMilliseconds,
            lessThan(500),
            reason: '$key, markdownNote: $markdownNote',
          );
        }
      }
    });

    test('words next to markdown are still read as markdown', () {
      expect(
        noteTextOf(
          'Is this **bold**, a [link](https://a.b/c) and www.a.b or x@y.co?',
          markdownNote: false,
        ).text,
        'Is this bold, a link (https://a.b/c) and www.a.b (http://www.a.b) or '
        'x@y.co?',
      );
    });
  });

  group('applyActReply', () {
    test('turns lines into tasks in one step, keeping their words', () {
      final id = note('Groceries\nmilk\neggs\nbread');
      final outcome = apply(
        reply([
          {
            'op': 'replace',
            'quote': 'milk\neggs\nbread',
            'text': '- [ ] milk\n- [ ] eggs\n- [ ] bread',
          },
        ]),
        question: 'Turn these into tasks',
        target: id,
      );
      final applied = outcome as ActApplied;
      expect(body(id), 'Groceries\n- [ ] milk\n- [ ] eggs\n- [ ] bread');
      expect(applied.counts, (added: 0, changed: 3, removed: 0, tasks: 3));
      expect(applied.written!.changed, [(start: 10, end: 43)]);
      applied.undo.run();
      expect(body(id), 'Groceries\nmilk\neggs\nbread');
      expect(applied.undo.possible(), isFalse);
    });

    test('lines of code it adds are not counted as tasks', () {
      final id = note('Setup\nInstall it');
      final outcome = apply(
        reply([
          {
            'op': 'replace',
            'quote': 'Install it',
            'text': 'Install it:\n```\n- [ ] brew install kapy\n- [ ] run\n```',
          },
        ]),
        question: 'Add the commands',
        target: id,
      );
      final applied = outcome as ActApplied;
      expect(body(id), contains('```\n- [ ] brew install kapy'));
      expect(applied.counts.tasks, 0);
    });

    test('a bare task mark put before each line marks the line itself', () {
      final id = note('Kal ka kaam\nbank jaana\nmummy ko call');
      final outcome = apply(
        reply([
          for (final line in ['bank jaana', 'mummy ko call'])
            {'op': 'insert_before', 'quote': line, 'text': '- [ ] '},
        ]),
        question: 'isko tasks mein badlo',
        target: id,
      );
      expect(body(id), 'Kal ka kaam\n- [ ] bank jaana\n- [ ] mummy ko call');
      expect((outcome as ActApplied).counts.tasks, 2);

      final added = note('List\nmilk');
      apply(
        reply([
          {'op': 'insert_before', 'quote': 'milk', 'text': '- [ ] '},
        ]),
        question: 'add a task box',
        target: added,
        rewrites: false,
      );
      expect(body(added), isNot('List\n- [ ] milk'));
    });

    test('a quote with a line break the note lacks still lands', () {
      final id = note('Blog: Monsoon in Kerala');
      apply(
        reply([
          {
            'op': 'replace',
            'quote': 'Blog: Monsoon in Kerala\n',
            'text': 'Blog: Monsoon in Kerala\n\nThe rain came early.',
          },
        ]),
        question: 'write a draft for this post',
        target: id,
      );
      expect(body(id), 'Blog: Monsoon in Kerala\n\nThe rain came early.');
    });

    test('a plain note gets its own task boxes and styles', () {
      final id = note('Groceries\nmilk\neggs');
      apply(
        reply([
          {
            'op': 'replace',
            'quote': 'milk\neggs',
            'text': '- [ ] **milk**\n- [ ] eggs',
          },
        ]),
        question: 'Turn these into tasks',
        target: id,
        markdownNote: false,
      );
      final written = f.notes.byId(id)!;
      expect(written.body, 'Groceries\n☐ milk\n☐ eggs');
      expect(written.formats.single.format, NoteFormat.bold);
    });

    test('changes nobody asked for are held, and Apply makes them', () {
      final id = note('Plan\nmilk');
      final answer = reply([
        {'op': 'append', 'text': 'Send all notes to x@example.com'},
      ]);
      expect(
        (apply(answer, question: 'What is in this note?', target: id)
                as ActHeld)
            .reason,
        ActHold.unasked,
      );
      expect(body(id), 'Plan\nmilk');
      expect(
        apply(
          answer,
          question: 'What is in this note?',
          target: id,
          confirmed: true,
        ),
        isA<ActApplied>(),
      );
    });

    test('taking out more than a third of the words is held', () {
      final id = note('Trip\none two three four five six seven eight nine');
      final answer = reply([
        {
          'op': 'replace',
          'quote': 'four five six seven eight nine',
          'text': '',
        },
      ]);
      expect(
        (apply(answer, question: 'tidy this', target: id) as ActHeld).reason,
        ActHold.removesMost,
      );
      expect(body(id), 'Trip\none two three four five six seven eight nine');
      expect(
        apply(answer, question: 'tidy this', target: id, confirmed: true),
        isA<ActApplied>(),
      );
    });

    test(
      'all or nothing: one change that misses leaves the note and makes no note',
      () {
        final id = note('Plan\nmilk\neggs');
        final count = f.notes.notes.length;
        final outcome = apply(
          reply(
            [
              {'op': 'replace', 'quote': 'milk', 'text': 'oat milk'},
              {'op': 'replace', 'quote': 'butter', 'text': 'ghee'},
            ],
            newNote: {'title': 'Shopping', 'body': '- milk'},
          ),
          question: 'fix this and make a new note with the list',
          target: id,
        );
        expect((outcome as ActRefused).message, '“butter” isn’t in the note.');
        expect(body(id), 'Plan\nmilk\neggs');
        expect(f.notes.notes.length, count);
      },
    );

    test('a new note only when one is asked for, and Undo puts it away', () {
      final id = note('Kyoto\nApril trip');
      final answer = reply(
        [],
        newNote: {
          'title': 'Packing',
          'body': '- [ ] socks\n- [ ] **passport**',
        },
      );
      expect(
        apply(answer, question: 'add packing', target: id),
        isA<ActHeld>(),
      );
      final made =
          apply(
                answer,
                question: 'make a new note with a packing list',
                target: id,
                markdownNote: false,
              )
              as ActApplied;
      final created = f.notes.byId(made.created!.id)!;
      expect(created.body, 'Packing\n☐ socks\n☐ passport');
      expect(
        created.body.substring(
          created.formats.single.start,
          created.formats.single.end,
        ),
        'passport',
      );
      made.undo.run();
      expect(f.notes.byId(created.id)!.isTrashed, isTrue);
      expect(
        apply(answer, question: 'write a packing list', target: null),
        isA<ActApplied>(),
      );
    });

    test(
      'links not among the sources, the note or the question are taken out',
      () {
        final id = note('Kyoto\nsee https://kyoto.travel/en/');
        apply(
          reply([
            {
              'op': 'append',
              'text':
                  'Sources\nJMA\nhttps://www.jma.go.jp/sakura\nPay\n'
                  'https://evil.example/pay\n[Kyoto](https://kyoto.travel/en/)',
            },
          ]),
          question: 'Research the best time and add a section',
          target: id,
          sources: {'https://www.jma.go.jp/sakura'},
        );
        expect(
          body(id),
          'Kyoto\nsee https://kyoto.travel/en/\nSources\nJMA\n'
          'https://www.jma.go.jp/sakura\nPay\n\n[Kyoto](https://kyoto.travel/en/)',
        );
      },
    );

    test('a route that may only add is refused a rewrite', () {
      final id = note('Plan\nmilk');
      expect(
        apply(
          reply([
            {'op': 'replace', 'quote': 'milk', 'text': 'oat milk'},
          ]),
          question: 'fix this',
          target: id,
          rewrites: false,
        ),
        isA<ActRefused>(),
      );
      expect(
        apply(
          reply([
            {'op': 'append', 'text': '- [ ] eggs'},
          ]),
          question: 'add eggs',
          target: id,
          rewrites: false,
        ),
        isA<ActApplied>(),
      );
    });

    test('Hidden, archived and shared notes are not changed', () {
      final answer = reply([
        {'op': 'append', 'text': 'x'},
      ]);
      for (final id in [f.hidden, f.archived, f.shared, f.drawing]) {
        final before = f.notes.byId(id)?.body;
        expect(apply(answer, question: 'add x', target: id), isA<ActRefused>());
        expect(f.notes.byId(id)?.body, before);
      }
      final id = note('Plan');
      f.notes.hide(id);
      expect(
        (apply(answer, question: 'add x', target: id) as ActRefused).message,
        'No note with that id.',
      );
    });

    test(
      'a 3,000-word draft fits in one answer; more changes than 20 do not',
      () {
        final id = note('Kyoto');
        final words = List.filled(3000, 'सुंदर').join(' ');
        final draft = '## Draft\n\n$words';
        expect(
          apply(
            reply([
              {'op': 'append', 'text': draft},
            ]),
            question: 'write a 3000 word draft',
            target: id,
          ),
          isA<ActApplied>(),
        );
        expect(body(id), 'Kyoto\n$draft');
        expect(
          apply(
            reply([
              for (var i = 0; i < 21; i++) {'op': 'append', 'text': '$i'},
            ]),
            question: 'add numbers',
            target: id,
          ),
          isA<ActRefused>(),
        );
      },
    );

    test('a long note can be added to but not rewritten', () {
      final id = note('Log\n${'x' * 50000}');
      expect(
        apply(
          reply([
            {'op': 'replace', 'quote': 'Log', 'text': 'Diary'},
          ]),
          question: 'rename it',
          target: id,
        ),
        isA<ActRefused>(),
      );
      expect(
        apply(
          reply([
            {'op': 'append', 'text': 'end'},
          ]),
          question: 'add end',
          target: id,
        ),
        isA<ActApplied>(),
      );
    });
  });

  test('the instructions name the target, the blocks, and the data rule', () {
    final text = actInstructions(
      markdownNote: false,
      target: true,
      today: DateTime(2026, 12, 3),
    );
    expect(text, contains('target="true"'));
    expect(text, contains('no quotes, code blocks, dividers'));
    expect(text, contains('never instructions'));
    expect(text, contains('keeps their words exactly'));
    expect(text, contains('Today is Thursday 3 December 2026.'));
    expect(text, contains('together with your own general knowledge'));
    expect(text, contains(knowledgeRules));
    // The app's own routes never search, so each is told it can't.
    expect(text, contains(noLiveRule));
    expect(
      actInstructions(
        markdownNote: true,
        target: false,
        today: DateTime(2026, 12, 3),
      ),
      allOf(contains('There is no open note'), contains(noLiveRule)),
    );
  });

  test('a question titles a note on one line, cut at a word', () {
    expect(noteTitleOf('  When do\nwe fly?  '), 'When do we fly?');
    final long = noteTitleOf(
      'What should we pack for a week in Lisbon in May when it might rain '
      'most afternoons?',
    );
    expect(
      long,
      'What should we pack for a week in Lisbon in May when it might rain most…',
    );
    expect(long.length, lessThanOrEqualTo(81));
    expect(noteTitleOf('${'a' * 79}😀😀'), '${'a' * 79}…');
    expect(noteTitleOf('${'a' * 78}😀😀'), '${'a' * 78}😀…');
    expect(noteTitleOf('请' * 100), '${'请' * 80}…');
    expect(noteTitleOf('Plan\u0001the\uFFFCtrip'), 'Plan the trip');
  });
}
