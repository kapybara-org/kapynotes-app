import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kapy_notes/ai/answer_engine.dart';
import 'package:kapy_notes/ai/answer_markdown.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/ai/kapy_ai_controller.dart';
import 'package:kapy_notes/ai/kapy_pages.dart';
import 'package:kapy_notes/ai/retrieval.dart';
import 'package:kapy_notes/billing/billing.dart';
import 'package:kapy_notes/calc/engine.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/mcp/mcp_library.dart';
import 'package:kapy_notes/sync/key_store.dart';

import 'ai_fakes.dart';
import 'fake_cli.dart';

final _usage = {
  'used': 3,
  'limit': 500,
  'remaining': 497,
  'resetsAt': testNow.add(const Duration(days: 14)).toUtc().toIso8601String(),
};

/// A draft long enough to be one, titled [title], with [line] at its end.
String _draft(
  String title, {
  String line = 'Travel insurance',
  int items = 8,
}) =>
    'Here it is.\n\n:::page $title\n'
    '${[for (var i = 0; i < items; i++) '- [ ] Item $i of the things to take along on the trip'].join('\n')}\n'
    '- [ ] $line\n'
    ':::';

AnswerPage? _pageOf(KapyMessage message) =>
    answerBlocks(message.text).whereType<AnswerPage>().firstOrNull;

void main() {
  late MemoryStore store;
  late FakeDeviceModel device;
  late FakeLocalTool codex;
  late List<http.Request> sent;
  late String Function() cloudSays;

  setUp(() {
    store = MemoryStore();
    device = FakeDeviceModel();
    codex = FakeLocalTool(KapyAccountKind.codex);
    sent = [];
    cloudSays = () => 'cloud answer';
  });

  late NotesStore notes;

  Future<KapyAiController> build({
    Billing? billing,
    CalcEngine? calculator,
    bool library = false,
    bool canCreate = true,
  }) async {
    notes = await notesWith([
      noteJson('note-7f3a', 'Lisbon trip\nflights booked, plumber Friday'),
    ], store: store);
    final ai = KapyAiController(
      store: store,
      notes: notes,
      library: library
          ? McpLibrary(
              notes: notes,
              engine: CalcEngine.new,
              canCreate: () => canCreate,
            )
          : null,
      device: device,
      billing: billing,
      token: () => 'session-token',
      client: MockClient((request) async {
        sent.add(request);
        return request.url.path.endsWith('/ai/usage')
            ? http.Response(jsonEncode(_usage), 200)
            : http.Response(
                jsonEncode({'answer': cloudSays(), 'usage': _usage}),
                200,
              );
      }),
      secrets: InMemorySecureStore(),
      codex: codex,
      claudeCode: FakeLocalTool(KapyAccountKind.claudeCode),
      apiBaseUrl: Uri.parse('https://api.test/'),
      now: () => testNow,
      environment: const {},
      toolHelper: FakeToolHelper(answers: false),
      calculator: calculator == null ? null : () => calculator,
    );
    addTearDown(ai.dispose);
    return ai;
  }

  List<Map<String, Object?>> asked() => [
    for (final request in sent)
      if (request.url.path.contains('/ai/answer'))
        jsonDecode(request.body) as Map<String, Object?>,
  ];

  Future<void> pickCodex(KapyAiController ai) async {
    ai.accounts;
    await settle();
    ai.pickModel(
      ai.accounts
          .firstWhere((account) => account.kind == KapyAccountKind.codex)
          .models
          .single,
    );
  }

  group('asking to change a draft', () {
    test('sends its latest version as a note "Page: " and its title, with '
        'no id of the draft or of a note, costs what a question costs, and '
        'its answer is the next version', () async {
      final ai = await build(billing: await billingOn(pro: true));
      cloudSays = () =>
          '${_draft('Packing list for Lisbon')}\n'
          '\nFrom [the trip](kapy:n1).';
      await ai.ask('Make me a packing list for Lisbon');
      await ai.proceed();
      final first = ai.current!.messages.last;
      final id = _pageOf(first)!.id!;
      expect(first.text, contains('[the trip](kapy:note/note-7f3a)'));

      cloudSays = () => _draft('Lisbon, what to take', items: 6);
      await ai.askAboutDraft(ai.current!, id, 'shorter');
      final body = asked().last;
      expect(body['question'], 'shorter');
      expect(body['rich'], 1);
      final notes = (body['notes']! as List).cast<Map<String, Object?>>();
      final page = notes.firstWhere(
        (note) => note['title'] == 'Page: Packing list for Lisbon',
      );
      expect(page.containsKey('ref'), isFalse);
      expect(page['text'], startsWith('- [ ] Item 0'));
      expect(page['text'], endsWith('- [ ] Travel insurance'));
      final words = jsonEncode(body);
      expect(words, isNot(contains(id)));
      expect(words, isNot(contains('note-7f3a')));

      final messages = ai.current!.messages;
      expect(messages[messages.length - 2].text, 'shorter');
      expect(_pageOf(messages.last)!.id, id);
      expect(asked(), hasLength(2));
      expect(
        [for (final draft in draftVersions(messages, id)) draft.messageId],
        [first.id, messages.last.id],
      );
    });

    test('Try again sends the draft again, keeps its id, and is one more '
        'version while the chat so far holds only the last', () async {
      final ai = await build();
      device.reply = _draft('Packing list for Lisbon');
      await ai.ask('Make me a packing list for Lisbon');
      final id = _pageOf(ai.current!.messages.last)!.id!;

      device.reply = _draft('Shorter list', items: 5);
      await ai.askAboutDraft(ai.current!, id, 'shorter');
      final once = device.asked.last;
      expect(once.changesDraft, isTrue);
      expect(once.handles, isNull);
      expect(instructionsFor(once), contains('starting "Page: "'));
      expect(once.notes.last.title, 'Page: Packing list for Lisbon');
      expect(once.notes.last.id, isEmpty);

      device.reply = _draft('Shorter list again', items: 4);
      await ai.tryAgain();
      expect(device.asked.last.notes.last.title, once.notes.last.title);
      final messages = ai.current!.messages;
      expect(
        [for (final message in messages) _pageOf(message)?.id],
        [null, id, null, id, id],
      );
      expect(draftVersions(messages, id), hasLength(3));

      device.reply = 'Fine.';
      await ai.ask('Thanks');
      final history = device.asked.last.history;
      expect(history, hasLength(4));
      expect(history.last.text, contains('Shorter list again'));
      expect(history.last.text, isNot(contains(id)));
    });

    test("this device's model asks only when the draft fits it, and "
        'otherwise says so without asking', () async {
      final ai = await build();
      device.reply = _draft('Big list', items: 120);
      await ai.ask('Make me a big list');
      final id = _pageOf(ai.current!.messages.last)!.id!;
      expect(
        latestDraft(ai.current!.messages, id)!.text.length,
        greaterThan(device.noteChars ~/ 2),
      );
      final before = device.asked.length;
      await ai.askAboutDraft(ai.current!, id, 'shorter');
      expect(device.asked, hasLength(before));
      final failed = ai.pending! as KapyFailed;
      expect(failed.message, contains('too long to change'));
      expect(failed.retry, isFalse);
    });

    test('asks nothing for a draft the chat does not hold, nor for no '
        'words', () async {
      final ai = await build();
      device.reply = _draft('Packing list');
      await ai.ask('Make me a packing list');
      final id = _pageOf(ai.current!.messages.last)!.id!;
      final before = device.asked.length;
      await ai.askAboutDraft(ai.current!, 'zzzz', 'shorter');
      await ai.askAboutDraft(ai.current!, id, '   ');
      expect(device.asked, hasLength(before));
      expect(ai.current!.messages, hasLength(2));
    });
  });

  group('a draft changed by hand', () {
    test('is a question and an answer holding the whole draft, marked '
        'edited, with no model asked and nothing counted', () async {
      final ai = await build(
        billing: await billingOn(pro: true),
        calculator: CalcEngine(),
      );
      cloudSays = () => _draft('Packing list for Lisbon');
      await ai.ask('Make me a packing list for Lisbon');
      await ai.proceed();
      final id = _pageOf(ai.current!.messages.last)!.id!;
      final requests = sent.length;

      const mine =
          '- [ ] Hat\n- [ ] Jacket\n\n:::calc\nFlights: 12400\nHotel: 18000\n'
          'Total\n:::';
      expect(ai.saveDraftEdit(ai.current!, id, mine), isTrue);
      expect(sent, hasLength(requests));
      final messages = ai.current!.messages;
      final question = messages[messages.length - 2];
      final answer = messages.last;
      expect(question.role, KapyRole.user);
      expect(question.text, 'Changed “Packing list for Lisbon” by hand');
      expect(question.text, draftEditedQuestion('Packing list for Lisbon'));
      expect(answer.role, KapyRole.assistant);
      expect(
        answer.text.split('\n').first,
        ':::page Packing list for Lisbon {#$id edited}',
      );
      expect(answer.model, isNull);
      expect(answer.credits, isNull);
      expect(ai.canTryAgain(ai.current!, answer), isFalse);
      expect(
        answer.text.split('\n').firstWhere((line) => line.startsWith('Total')),
        matches(RegExp(r'^Total: .*30,?400')),
      );
      final page = _pageOf(answer)!;
      expect(page.id, id);
      expect(page.edited, isTrue);
      final latest = latestDraft(messages, id)!;
      expect(latest.edited, isTrue);
      expect(latest.text, startsWith('- [ ] Hat\n- [ ] Jacket'));

      expect(ai.saveDraftEdit(ai.current!, id, latest.text), isFalse);
      expect(ai.saveDraftEdit(ai.current!, id, '  '), isFalse);
      expect(ai.saveDraftEdit(ai.current!, 'zzzz', 'x'), isFalse);
      expect(ai.current!.messages, hasLength(messages.length));
    });
  });

  test("a sum's total is written into its Total line as the answer is "
      'kept', () async {
    final ai = await build(calculator: CalcEngine());
    device.reply = ':::calc\nFlights: 12400\nHotel: 18000\nTotal: 1\n:::';
    await ai.ask('How much was Lisbon?');
    final kept = ai.current!.messages.last.text;
    final total = kept.split('\n')[3];
    expect(total, startsWith('Total: '));
    expect(total.replaceAll(RegExp(r'[^\d]'), ''), '30400');
  });

  test('a short page is kept as an ordinary answer', () async {
    final ai = await build();
    device.reply = ':::page Groceries\n- Milk\n- Bread\n:::';
    await ai.ask('What do I need?');
    expect(ai.current!.messages.last.text, '### Groceries\n- Milk\n- Bread');
  });

  test("the chat so far holds the latest two answers' drafts whole, "
      'without ids, and older ones as a line', () async {
    final ai = await build();
    for (final title in ['First list', 'Second list', 'Third list']) {
      device.reply = _draft(title);
      await ai.ask('Make the $title');
    }
    device.reply = 'Done.';
    await ai.ask('Which is longest?');
    final history = [
      for (final message in device.asked.last.history) message.text,
    ];
    expect(history[1], 'Here it is.\n\n[Page “First list”, 9 lines]');
    expect(history[3], startsWith('Here it is.\n\n:::page Second list\n'));
    expect(history[5], startsWith('Here it is.\n\n:::page Third list\n'));
    expect(history.join(), isNot(contains('{#')));
  });

  group('earlier in this chat', () {
    test('a long chat sends the earlier messages that match the question, '
        'not those already going, as one note; this device\'s model gets '
        'none', () async {
      final ai = await build();
      await pickCodex(ai);
      codex.reply = 'Noted.';
      await ai.ask('Start of the house chat');
      await ai.proceed();
      codex.reply = 'The plumber quoted 4,500 for the leak.';
      await ai.ask('What did the plumber quote?');
      for (var i = 0; i < 8; i++) {
        codex.reply = 'Answer $i';
        await ai.ask('Question $i');
      }
      codex.reply = 'Friday.';
      await ai.ask('When is the plumber coming for the leak?');
      final request = codex.asked.last;
      expect(request.history, hasLength(AnswerRequest.maxHistory));
      expect([
        for (final message in request.history) message.text,
      ], isNot(contains('The plumber quoted 4,500 for the leak.')));
      final note = request.notes.firstWhere(
        (note) => note.title == 'Earlier in this chat',
      );
      expect(note.id, isEmpty);
      expect(
        note.text,
        'The person asked:\nWhat did the plumber quote?\n\n'
        'Kapy AI answered:\nThe plumber quoted 4,500 for the leak.',
      );
      expect(
        questionTerms('When is the plumber coming for the leak?'),
        contains('plumber'),
      );

      ai.pickModel(FakeDeviceModel.apple);
      await ai.ask('And the plumber?');
      expect(
        device.asked.last.notes.where(
          (note) => note.title == 'Earlier in this chat',
        ),
        isEmpty,
      );
    });

    test('a short chat sends no such note', () async {
      final ai = await build();
      await pickCodex(ai);
      codex.reply = 'The plumber quoted 4,500.';
      await ai.ask('What did the plumber quote?');
      await ai.proceed();
      await ai.ask('And the plumber?');
      expect(
        codex.asked.last.notes.where(
          (note) => note.title == 'Earlier in this chat',
        ),
        isEmpty,
      );
    });
  });

  group('keeping a draft in a note', () {
    Future<(KapyAiController, KapyChat, KapyDraft)> drafted({
      bool library = true,
      bool canCreate = true,
    }) async {
      final ai = await build(
        billing: await billingOn(pro: true),
        library: library,
        canCreate: canCreate,
      );
      cloudSays = () =>
          '${_draft('Packing list for Lisbon')}\n\nAs in [the trip](kapy:n1).';
      await ai.ask('What should I pack for Lisbon?');
      await ai.proceed();
      final chat = ai.current!;
      final id = _pageOf(chat.messages.last)!.id!;
      return (ai, chat, latestDraft(chat.messages, id)!);
    }

    test('New note keeps the version as a note titled with the draft, its '
        'links as words, and Undo takes it back', () async {
      final (ai, chat, draft) = await drafted();
      expect(ai.canKeepDrafts, isTrue);
      final kept = ai.saveDraftAsNote(chat, draft.id, draft.messageId);
      expect(kept.refused, isNull);
      final note = notes.byId(kept.noteId!)!;
      expect(note.title, 'Packing list for Lisbon');
      expect(note.body, contains('Item 0 of the things to take along'));
      expect(note.body, contains('Travel insurance'));
      expect(note.body, isNot(contains(':::')));
      expect(note.body, isNot(contains('kapy:')));
      expect(note.body, isNot(contains(draft.id)));

      expect(kept.undo!(), isTrue);
      expect(notes.byId(kept.noteId!)!.isTrashed, isTrue);
      // Nothing was asked and nothing was counted.
      expect(asked(), hasLength(1));
    });

    test('Add to puts the version at the end of the note as one step, and '
        'Undo takes it out while what it added is as it left it', () async {
      final (ai, chat, draft) = await drafted();
      const before = 'Lisbon trip\nflights booked, plumber Friday';
      final kept = ai.addDraftToNote(
        chat,
        draft.id,
        draft.messageId,
        'note-7f3a',
      );
      expect(kept.noteId, 'note-7f3a');
      final body = notes.byId('note-7f3a')!.body;
      expect(body, startsWith(before));
      expect(body, contains('Travel insurance'));
      expect(kept.undo!(), isTrue);
      expect(notes.byId('note-7f3a')!.body, before);

      final again = ai.addDraftToNote(
        chat,
        draft.id,
        draft.messageId,
        'note-7f3a',
      );
      // The person changed what it added: Undo leaves it as they made it.
      final changed = notes.byId('note-7f3a')!;
      notes.updateBody(
        changed.id,
        changed.body.replaceFirst('Travel insurance', 'Insurance, done'),
      );
      expect(again.undo!(), isFalse);
      expect(notes.byId('note-7f3a')!.body, contains('Insurance, done'));
    });

    test('says why when it can’t, and keeps nothing', () async {
      final (ai, chat, draft) = await drafted(canCreate: false);
      final count = notes.allNotes.length;
      final kept = ai.saveDraftAsNote(chat, draft.id, draft.messageId);
      expect(kept.noteId, isNull);
      expect(kept.refused, contains('note limit'));
      expect(kept.undo, isNull);
      expect(notes.allNotes, hasLength(count));

      final missing = ai.addDraftToNote(chat, draft.id, draft.messageId, 'x');
      expect(missing.noteId, isNull);
      expect(missing.refused, isNotNull);
    });

    test('a draft or an answer the chat doesn’t hold keeps nothing', () async {
      final (ai, chat, draft) = await drafted();
      final count = notes.allNotes.length;
      expect(
        ai.saveDraftAsNote(chat, 'nothere', draft.messageId).noteId,
        isNull,
      );
      expect(ai.saveDraftAsNote(chat, draft.id, 'nothere').noteId, isNull);
      expect(notes.allNotes, hasLength(count));

      final (without, other, otherDraft) = await drafted(library: false);
      expect(without.canKeepDrafts, isFalse);
      expect(
        without
            .saveDraftAsNote(other, otherDraft.id, otherDraft.messageId)
            .noteId,
        isNull,
      );
    });
  });
}
