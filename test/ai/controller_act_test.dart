import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:file_selector/file_selector.dart';
import 'package:http/testing.dart';
import 'package:kapy_notes/ai/kapy_attachment.dart';
import 'package:kapy_notes/ai/media_native.dart';
import 'package:kapy_notes/ai/note_media.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/ai/kapy_ai_controller.dart';
import 'package:kapy_notes/ai/note_actions.dart'
    show asksForChange, kapyAiResearch;
import 'package:kapy_notes/ai/task_note.dart';
import 'package:kapy_notes/calc/engine.dart';
import 'package:kapy_notes/data/blob_store.dart';
import 'package:kapy_notes/data/note_attachment.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/mcp/mcp_library.dart';
import 'package:kapy_notes/sync/key_store.dart';
import 'package:kapy_notes/ui/editor/change_wash.dart';

import 'ai_fakes.dart';

const _kyoto = 'Kyoto in April\nBefore we go\nSuica card\nrain jacket';

void main() {
  late MemoryStore store;
  late NotesStore notes;
  late FakeDeviceModel device;
  late List<http.Request> sent;
  late Map<String, Object?> act;
  late String answered;
  late String? noResearch;

  setUp(() async {
    store = MemoryStore();
    notes = await notesWith([noteJson('kyoto', _kyoto)], store: store);
    device = FakeDeviceModel();
    sent = [];
    act = {'reply': 'Done.'};
    answered = 'cloud answer';
    noResearch = null;
    ChangeWash.latest.value = null;
  });

  Map<String, Object?> sentBody(String path) =>
      jsonDecode(
            sent.lastWhere((request) => request.url.path.endsWith(path)).body,
          )
          as Map<String, Object?>;

  Future<KapyAiController> build({
    bool library = true,
    bool cloud = true,
    bool canCreate = true,
    CalcEngine? calculator,
    bool markdown = false,
    KapyAttachmentStore? attachments,
    NoteMediaReader? media,
  }) async {
    final ai = KapyAiController(
      store: store,
      notes: notes,
      device: device,
      billing: await billingOn(pro: true),
      token: () => 'session-token',
      client: MockClient((request) async {
        sent.add(request);
        final usage = {
          'used': 3,
          'limit': 500,
          'remaining': 497,
          'resetsAt': testNow.add(const Duration(days: 9)).toIso8601String(),
        };
        if (request.url.path.endsWith('/ai/act')) {
          if (noResearch != null &&
              (jsonDecode(request.body) as Map)['research'] == true) {
            return http.Response(
              jsonEncode({'error': noResearch, 'usage': usage}),
              noResearch == 'research off' ? 503 : 429,
            );
          }
          return http.Response(
            jsonEncode({...act, 'usage': usage, 'credits': 2}),
            200,
          );
        }
        return http.Response(
          jsonEncode({'answer': answered, 'usage': usage}),
          200,
        );
      }),
      secrets: InMemorySecureStore(),
      apiBaseUrl: Uri.parse('https://api.test/'),
      now: () => testNow,
      environment: const {},
      library: library
          ? McpLibrary(
              notes: notes,
              engine: CalcEngine.new,
              canCreate: () => canCreate,
            )
          : null,
      markdownNote: () => markdown,
      calculator: calculator == null ? null : () => calculator,
      attachments: attachments,
      media: media,
    );
    addTearDown(ai.dispose);
    if (!cloud) ai.defaultModel = FakeDeviceModel.apple;
    return ai;
  }

  KapyMessage answerOf(KapyAiController ai) => ai.current!.messages.last;

  /// Asks about the note, past Kapy AI Cloud's first-use consent.
  Future<void> ask(
    KapyAiController ai,
    String question, {
    String? noteId,
    List<KapyAttachment> attached = const [],
  }) async {
    await ai.ask(question, noteId: noteId, attached: attached);
    if (ai.pending is KapyCloudConsent) await ai.proceed();
  }

  group('a calculation line is read with the result the note shows', () {
    String readText(String path) =>
        ((sentBody(path)['notes']! as List).single as Map)['text']! as String;

    Future<String> asked(
      String body,
      String question, {
      CalcEngine? calculator,
      bool markdown = false,
      bool hidden = false,
    }) async {
      store = MemoryStore();
      notes = await notesWith([noteJson('budget', body)], store: store);
      if (hidden) notes.setCalculationsHidden('budget', hidden: true);
      final ai = await build(
        calculator: calculator ?? CalcEngine(),
        markdown: markdown,
      );
      await ask(ai, question, noteId: 'budget');
      return readText('/ai/answer');
    }

    test('a plain sum', () async {
      expect(
        await asked(
          'Trip budget\nHotel 100\nFood 250\ntotal',
          'What is my total?',
        ),
        'Trip budget\nHotel 100 → 100\nFood 250 → 250\ntotal → 350',
      );
    });

    test('a currency total, as the note formats it', () async {
      expect(
        await asked('Trip\nHotel \$100\nFood \$250\ntotal', 'How much?'),
        'Trip\nHotel \$100 → 100.00 USD\nFood \$250 → 250.00 USD\n'
        'total → 350.00 USD',
      );
    });

    test('a line still waiting on exchange rates says nothing it does not '
        'show, and the rest still read', () async {
      const body = 'Trip\nFood 250\ntotal\n100 usd in eur';
      expect(
        await asked(body, 'What is my total?'),
        'Trip\nFood 250 → 250\ntotal → 250\n100 usd in eur',
      );
      expect(
        await asked(
          body,
          'What is my total?',
          calculator: CalcEngine(ratesPerUsd: const {'EUR': 0.9}),
        ),
        endsWith('100 usd in eur → 90.00 EUR'),
      );
    });

    test('a markdown note reads only the results it shows: none on a list '
        'item or in code', () async {
      expect(
        await asked(
          'Budget\n- 200 + 50\n```\nx = 2 * 3\n```\nHotel 100\nFood 250\ntotal',
          'What is my total?',
          markdown: true,
        ),
        'Budget\n- 200 + 50\n```\nx = 2 * 3\n```\nHotel 100 → 100\n'
        'Food 250 → 250\ntotal → 350',
      );
    });

    test('a note whose calculations are hidden reads none', () async {
      expect(
        await asked(
          'Trip budget\nHotel 100\nFood 250\ntotal',
          'What is my total?',
          hidden: true,
        ),
        'Trip budget\nHotel 100\nFood 250\ntotal',
      );
    });

    test('a line that only states its value adds nothing to it', () async {
      expect(
        await asked('Packing\nClips: 25mm\nrain jacket', 'What do I pack?'),
        'Packing\nClips: 25mm\nrain jacket',
      );
    });

    test(
      'a change reads the note as it is written, so its quotes match',
      () async {
        act['changes'] = [
          {'op': 'replace', 'quote': 'Hotel 100', 'text': 'Hotel 120'},
        ];
        store = MemoryStore();
        notes = await notesWith([
          noteJson('budget', 'Trip budget\nHotel 100\nFood 250\ntotal'),
        ], store: store);
        final ai = await build(calculator: CalcEngine());
        await ask(ai, 'Change the hotel to 120', noteId: 'budget');
        expect(readText('/ai/act'), 'Trip budget\nHotel 100\nFood 250\ntotal');
        expect(notes.byId('budget')!.body, contains('Hotel 120'));
      },
    );
  });

  test('a change is read whole, never streamed', () async {
    final writing = StreamController<String>();
    device.reply = jsonEncode({
      'reply': 'Added.',
      'changes': [
        {'op': 'append', 'text': 'Passport'},
      ],
    });
    final ai = await build(cloud: false);
    device.writing = writing;
    final asking = ask(ai, 'Add passport to the list', noteId: 'kyoto');
    expect(ai.streamed, isNull);
    await asking;
    expect(writing.hasListener, isFalse);
    expect(device.asked.last.act, isNotNull);
    expect(notes.byId('kyoto')!.body, '$_kyoto\nPassport');
  });

  test('a question with a change word that only asks to know gets its '
      'answer, and is never sent to be made', () async {
    final ai = await build();
    await ask(ai, 'Which tasks are left in this note?', noteId: 'kyoto');
    await ask(ai, 'What should I add to this list?', noteId: 'kyoto');

    expect(sent.where((r) => r.url.path.endsWith('/ai/act')), isEmpty);
    final answer = answerOf(ai);
    expect(answer.text, 'cloud answer');
    expect(answer.act, isNull);
    expect(ai.pending, isNull);
    expect(notes.byId('kyoto')!.body, _kyoto);
  });

  test('a change it was asked for is made at once, washed, and undone in '
      'one step', () async {
    act['changes'] = [
      {
        'op': 'replace',
        'quote': 'Suica card\nrain jacket',
        'text': '- [ ] Buy a Suica card\n- [ ] Pack the rain jacket',
      },
    ];
    final ai = await build();
    await ask(ai, 'Turn these lines into tasks', noteId: 'kyoto');

    final body = sentBody('/ai/act');
    expect(body['target'], 0);
    expect(body['research'], isFalse);
    expect(body['markdownNote'], isFalse);
    final changed = notes.byId('kyoto')!.body;
    expect(changed, contains('Buy a Suica card'));
    expect(changed, contains('Pack the rain jacket'));
    expect(changed, isNot(contains('\nrain jacket')));

    final answer = answerOf(ai);
    expect(answer.text, 'Done.');
    expect(answer.credits, 2);
    expect(answer.act!.status, KapyActStatus.applied);
    expect(answer.act!.tasks, 2);
    expect(answer.act!.noteId, 'kyoto');
    expect(answer.act!.lines, [
      (added: false, text: 'Suica card'),
      (added: false, text: 'rain jacket'),
      (added: true, text: 'Buy a Suica card'),
      (added: true, text: 'Pack the rain jacket'),
    ]);
    final wash = ChangeWash.latest.value!;
    expect(wash.noteId, 'kyoto');
    expect(wash.body, changed);
    expect(
      wash.ranges.map((range) => range.textInside(changed)).join(),
      contains('Buy a Suica card'),
    );

    expect(ai.canUndo(answer), isTrue);
    ai.undo(answer);
    expect(notes.byId('kyoto')!.body, _kyoto);
    expect(answerOf(ai).act!.status, KapyActStatus.undone);
    expect(ai.canUndo(answerOf(ai)), isFalse);
  });

  test(
    'while looking things up is held, a question that asks to gets its '
    'change from what the model knows, says so, and shows no offer or sources',
    () async {
      act['changes'] = [
        {'op': 'append', 'text': 'Cherry blossoms\nUsually early April.'},
      ];
      final ai = await build();
      await ask(
        ai,
        'Research when the cherry blossoms peak and add a section',
        noteId: 'kyoto',
      );
      expect(ai.pending, isNull);
      expect(sentBody('/ai/act')['research'], isFalse);
      final answer = answerOf(ai);
      expect(answer.act!.status, KapyActStatus.applied);
      expect(answer.act!.sources, isEmpty);
      expect(answer.leftOut, [
        'Nothing was looked up online. This comes from what Kapy AI already '
            'knows.',
      ]);
      expect(notes.byId('kyoto')!.body, contains('Usually early April.'));
    },
  );

  group('with looking things up on', () {
    setUp(() => kapyAiResearch = true);
    tearDown(() => kapyAiResearch = false);

    test('research is asked for only when the question asks for it', () async {
      act['changes'] = [
        {'op': 'append', 'text': 'Cherry blossoms\nEarly April.'},
      ];
      act['sources'] = ['https://www.japan.travel/en/'];
      final ai = await build();
      const asked = 'Research when the cherry blossoms peak and add a section';
      await ask(ai, asked, noteId: 'kyoto');
      // Once per device, it says what looking things up sends and costs.
      expect(ai.pending, isA<KapyResearchConsent>());
      expect((ai.pending! as KapyResearchConsent).own, isFalse);
      expect(sent.where((r) => r.url.path.endsWith('/ai/act')), isEmpty);
      await ai.proceed();

      expect(sentBody('/ai/act')['research'], isTrue);
      final made = answerOf(ai).act!;
      expect(made.status, KapyActStatus.applied);
      expect(made.sources, ['https://www.japan.travel/en/']);
      expect(ai.working, isNull);

      await ask(ai, asked, noteId: 'kyoto');
      expect(ai.pending, isNull);
      expect(sentBody('/ai/act')['research'], isTrue);
    });

    test(
      'Change without looking up makes the change from the notes alone',
      () async {
        act['changes'] = [
          {'op': 'append', 'text': 'Blossoms: check nearer the time'},
        ];
        final ai = await build();
        await ask(
          ai,
          'Look up the blossom dates and add them',
          noteId: 'kyoto',
        );
        expect(ai.pending, isA<KapyResearchConsent>());
        await ai.withoutLookingUp();
        expect(ai.pending, isNull);
        expect(sentBody('/ai/act')['research'], isFalse);
        expect(answerOf(ai).act!.status, KapyActStatus.applied);
        expect(answerOf(ai).leftOut, isEmpty);
      },
    );

    for (final refusal in ['research off', 'research needs credits']) {
      test("when the server won't look things up ($refusal), the same change "
          'is made without, saying nothing of it', () async {
        noResearch = refusal;
        act['changes'] = [
          {'op': 'append', 'text': 'Blossoms: check nearer the time'},
        ];
        final ai = await build();
        await ask(
          ai,
          'Look up the blossom dates and add them',
          noteId: 'kyoto',
        );
        await ai.proceed();

        final acts = [
          for (final request in sent)
            if (request.url.path.endsWith('/ai/act'))
              (jsonDecode(request.body) as Map)['research'],
        ];
        expect(acts, [true, false]);
        expect(ai.pending, isNull);
        expect(answerOf(ai).act!.status, KapyActStatus.applied);
        expect(answerOf(ai).act!.sources, isEmpty);
        expect(notes.byId('kyoto')!.body, contains('check nearer the time'));
        expect(answerOf(ai).leftOut, [
          'Nothing was looked up online. This comes from what Kapy AI '
              'already knows.',
        ]);
      });
    }
  });

  group('a note from what the person sent', () {
    late Directory temp;
    late KapyAttachmentStore files;

    setUp(() async {
      temp = await Directory.systemTemp.createTemp('kapy-task-note');
      addTearDown(() => temp.delete(recursive: true));
      files = KapyAttachmentStore(
        blobs: BlobStore(directory: Directory('${temp.path}/ai-attachments')),
      );
      store = MemoryStore();
      store.data['notes.v1'] = [noteJson('kyoto', _kyoto)];
      store.data['kapyAi.v1'] = {'cloudLatestConsent': true};
      notes = NotesStore(
        store,
        now: () => testNow,
        blobs: BlobStore(directory: Directory('${temp.path}/blobs')),
      );
      await notes.load();
      act = {
        'reply': 'Made a note for Rahul with a task to call him.',
        'changes': <Object?>[],
        'newNote': null,
        'actions': [
          {
            'do': taskNoteAction,
            'input': jsonEncode({
              'title': 'Rahul Sharma, Acme Corp',
              'task': 'Call Rahul Sharma',
              'when': {'words': '7th Nov', 'date': '2026-11-07', 'time': null},
              'details': [
                {'label': 'Phone', 'value': '+91 98200 12345'},
              ],
            }),
          },
        ],
      };
    });

    Future<KapyAiController> withFiles({bool cloud = true}) => build(
      cloud: cloud,
      attachments: files,
      media: NoteMediaReader(
        blobs: notes.blobs,
        native: const _NoNative(),
        cache: () async => Directory('${temp.path}/cache'),
        attachments: files.blobs,
      ),
    );

    Future<KapyAttachment> invoice(KapyAiController ai) async {
      final path = '${temp.path}/invoice.txt';
      await File(path).writeAsString('Invoice 1042 from Acme Corp');
      return (await ai.attachFiles([XFile(path)])).attached.single;
    }

    test('is made with the file on top, the task under it and one Undo; '
        'the card names both and the task opens washed', () async {
      final ai = await withFiles();
      await ask(
        ai,
        'Remind me to call this client on 7th Nov',
        attached: [await invoice(ai)],
      );

      final offered = [
        for (final spec in sentBody('/ai/act')['actions']! as List)
          (spec as Map)['name'],
      ];
      expect(offered, contains(taskNoteAction));
      final answer = answerOf(ai);
      expect(answer.text, 'Made a note for Rahul with a task to call him.');
      final act = answer.act!;
      expect(act.status, KapyActStatus.applied);
      final note = notes.byId(act.taskNoteId!)!;
      expect(
        note.body,
        'Rahul Sharma, Acme Corp\n${NoteAttachmentRef.placeholder}\n'
        '☐ Call Rahul Sharma · 7 Nov 2027\nPhone: +91 98200 12345',
      );
      expect(note.attachments.single, isA<NoteFileRef>());
      expect(act.task!.when!.nextYear, isTrue);

      ai.markTask(answer);
      final wash = ChangeWash.latest.value!;
      expect(wash.noteId, note.id);
      expect(
        wash.ranges.single.textInside(note.body),
        'Call Rahul Sharma · 7 Nov 2027',
      );

      expect(ai.canUndo(answer), isTrue);
      ai.undo(answer);
      expect(notes.byId(note.id)!.isTrashed, isTrue);
      expect(answerOf(ai).act!.status, KapyActStatus.undone);
    });

    test('washes the task, not a title made from the same words', () async {
      final ai = await withFiles();
      act['actions'] = [
        {
          'do': taskNoteAction,
          'input': jsonEncode({'title': null, 'task': 'Call Rahul Sharma'}),
        },
      ];
      await ask(
        ai,
        'Remind me to call this client',
        attached: [await invoice(ai)],
      );
      final answer = answerOf(ai);
      final note = notes.byId(answer.act!.taskNoteId!)!;
      expect(note.body, startsWith('Call Rahul Sharma\n'));
      ai.markTask(answer);
      final range = ChangeWash.latest.value!.ranges.single;
      expect(range.start, note.body.indexOf('☐ ') + 2);
      expect(range.textInside(note.body), 'Call Rahul Sharma');
    });

    test('keeps its task and date through the chat’s record', () async {
      final ai = await withFiles();
      await ask(
        ai,
        'Remind me to call this client on 7th Nov',
        attached: [await invoice(ai)],
      );
      final act = answerOf(ai).act!;
      expect(KapyAct.fromJson(jsonDecode(jsonEncode(act.toJson()))), act);
    });

    test(
      'a plain new note the model wrote still gets the files on top',
      () async {
        final ai = await withFiles();
        act = {
          'reply': 'Made a note of the invoice.',
          'changes': <Object?>[],
          'newNote': {'title': 'Acme invoice', 'body': 'Invoice 1042'},
          'actions': <Object?>[],
        };
        await ask(ai, 'Make a note of this', attached: [await invoice(ai)]);
        final made = answerOf(ai).act!;
        expect(made.newNoteId, isNull);
        expect(made.task, isNull);
        final note = notes.byId(made.taskNoteId!)!;
        expect(
          note.body,
          'Acme invoice\n${NoteAttachmentRef.placeholder}\nInvoice 1042',
        );
        expect(note.attachments.single, isA<NoteFileRef>());
        ai.undo(answerOf(ai));
        expect(notes.byId(note.id)!.isTrashed, isTrue);
      },
    );

    test('the device’s model says it can’t put the files in a note', () async {
      final ai = await withFiles(cloud: false);
      device.reply = jsonEncode({
        'reply': 'Done.',
        'changes': <Object?>[],
        'newNote': {'title': 'Rahul', 'body': '- [ ] Call Rahul'},
        'actions': <Object?>[],
      });
      await ask(
        ai,
        'Make a note of this and remind me to call him',
        attached: [await invoice(ai)],
      );
      expect(
        answerOf(ai).leftOut,
        contains(
          'Kapy AI on this device can’t put attached files in a note. Pick '
          'Kapy AI Cloud to make a note from them.',
        ),
      );
    });

    test('says so when a file asked about has gone from this device', () async {
      final ai = await withFiles();
      final file = await invoice(ai);
      await files.blobs.delete(file.hash);
      await ask(
        ai,
        'Remind me to call this client on 7th Nov',
        attached: [file],
      );
      final act = answerOf(ai).act;
      expect(act?.taskNoteId, isNull);
      expect(
        act?.refused.single,
        contains('“invoice.txt” isn’t on this device'),
      );
      expect(notes.allNotes.map((note) => note.id), ['kyoto']);
    });

    test('“remind me” asks for a change in English, Hindi and Hinglish', () {
      for (final question in [
        'Remind me to call this client on 7th Dec',
        'can you remind me to pay this invoice next Friday',
        'is client ko kal call karna yaad dila dena',
        'इस क्लाइंट को कल कॉल करना याद दिलाना',
      ]) {
        expect(asksForChange(question), isTrue, reason: question);
      }
    });
  });

  test('a question that asks for no change is answered in words', () async {
    final ai = await build();
    await ask(ai, 'When do we fly?', noteId: 'kyoto');
    expect(sent.where((r) => r.url.path.endsWith('/ai/act')), isEmpty);
    expect(answerOf(ai).text, 'cloud answer');
    expect(answerOf(ai).act, isNull);
  });

  test('a build without a library answers a change in words', () async {
    final ai = await build(library: false);
    await ask(ai, 'Turn these lines into tasks', noteId: 'kyoto');
    expect(sent.where((r) => r.url.path.endsWith('/ai/act')), isEmpty);
    expect(answerOf(ai).act, isNull);
    expect(notes.byId('kyoto')!.body, _kyoto);
  });

  test("the device's model only adds, and never looks things up", () async {
    device.reply = jsonEncode({
      'reply': 'Done.',
      'changes': [
        {'op': 'replace', 'quote': 'Suica card', 'text': 'Buy a Suica card'},
      ],
    });
    final ai = await build(cloud: false);
    await ask(ai, 'Research and fix the Suica line', noteId: 'kyoto');
    expect(device.asked.last.act!.research, isFalse);
    expect(notes.byId('kyoto')!.body, _kyoto);
    expect(answerOf(ai).act, isNull);
    expect(answerOf(ai).text, contains('can only add to notes'));

    device.reply = jsonEncode({
      'reply': 'Added.',
      'changes': [
        {'op': 'append', 'text': 'Passport'},
      ],
    });
    await ask(ai, 'Add passport to the list', noteId: 'kyoto');
    expect(notes.byId('kyoto')!.body, '$_kyoto\nPassport');
    expect(answerOf(ai).act!.added, 1);
    expect(answerOf(ai).leftOut, isEmpty);

    await ask(ai, 'Look up opening hours and add them', noteId: 'kyoto');
    expect(answerOf(ai).leftOut, [
      'Nothing was looked up online. This comes from what Kapy AI already '
          'knows.',
    ], reason: 'looking things up is held');

    kapyAiResearch = true;
    addTearDown(() => kapyAiResearch = false);
    await ask(ai, 'Look up opening hours and add them', noteId: 'kyoto');
    expect(
      answerOf(ai).leftOut.first,
      'Looking things up needs Kapy AI Cloud or your own account. Here, '
      'Kapy AI can only use your notes.',
    );
  });

  test('a new note nobody asked for waits for Apply, and Undo puts it in '
      'Recently deleted', () async {
    act['newNote'] = {'title': 'Packing', 'body': 'Passport\nAdapter'};
    final ai = await build();
    final before = notes.allNotes.length;
    await ask(ai, 'Add a packing list', noteId: 'kyoto');

    final held = answerOf(ai);
    expect(held.act!.status, KapyActStatus.suggested);
    expect(held.act!.removesMost, isFalse);
    expect(held.act!.lines.first, (added: true, text: 'Packing'));
    expect(notes.allNotes.length, before);
    expect(ai.canApply(held), isTrue);

    ai.applySuggestion(held);
    final applied = answerOf(ai);
    expect(applied.act!.status, KapyActStatus.applied);
    final id = applied.act!.newNoteId!;
    expect(notes.byId(id)!.body, contains('Passport'));
    expect(ai.canApply(applied), isFalse);

    ai.undo(applied);
    expect(notes.byId(id)!.isTrashed, isTrue);
    expect(answerOf(ai).act!.status, KapyActStatus.undone);
  });

  test('a change that takes out most of the note is held, and Dismiss '
      'leaves it as it is', () async {
    act['changes'] = [
      {
        'op': 'replace',
        'quote': 'Before we go\nSuica card\nrain jacket',
        'text': 'Packed',
      },
    ];
    final ai = await build();
    await ask(ai, 'Clean up this note', noteId: 'kyoto');
    final held = answerOf(ai);
    expect(held.act!.status, KapyActStatus.suggested);
    expect(held.act!.removesMost, isTrue);
    expect(notes.byId('kyoto')!.body, _kyoto);

    ai.dismissSuggestion(held);
    expect(answerOf(ai).act!.status, KapyActStatus.dismissed);
    expect(ai.canApply(answerOf(ai)), isFalse);
    expect(notes.byId('kyoto')!.body, _kyoto);
  });

  test('Undo after the person changed those lines says so and keeps their '
      'words', () async {
    act['changes'] = [
      {'op': 'replace', 'quote': 'rain jacket', 'text': 'rain jacket and hat'},
    ];
    final ai = await build();
    await ask(ai, 'Update the jacket line', noteId: 'kyoto');
    final answer = answerOf(ai);
    notes.updateBody(
      'kyoto',
      _kyoto.replaceFirst('rain jacket', 'rain jacket, hat and gloves'),
    );

    ai.undo(answer);
    expect(notes.byId('kyoto')!.body, contains('hat and gloves'));
    expect((ai.pending! as KapyFailed).message, contains('can’t be undone'));
    expect(answerOf(ai).act!.status, KapyActStatus.applied);
    expect(ai.canUndo(answerOf(ai)), isFalse);
  });

  test(
    "an answer that isn't a usable change fails and changes nothing",
    () async {
      act = {'answer': 'no reply field'};
      final ai = await build();
      await ask(ai, 'Turn these lines into tasks', noteId: 'kyoto');
      expect(ai.pending, isA<KapyFailed>());
      expect(notes.byId('kyoto')!.body, _kyoto);
      expect(ai.current!.messages.last.role, KapyRole.user);
    },
  );

  test('a refused change is the answer, with no card', () async {
    act['changes'] = [
      {'op': 'replace', 'quote': 'not in the note', 'text': 'x'},
    ];
    final ai = await build();
    await ask(ai, 'Change the hotel line', noteId: 'kyoto');
    expect(answerOf(ai).act, isNull);
    expect(answerOf(ai).text, isNot('Done.'));
    expect(notes.byId('kyoto')!.body, _kyoto);
  });

  test('New note keeps an answer as a note of its own, titled with its '
      'question, without links its sources lack', () async {
    answered =
        'Two are left: a [rain jacket](https://evil.example/pay) and '
        'a Suica card, see https://evil.example/now';
    final ai = await build();
    await ask(ai, 'Which tasks are left\nin this note?', noteId: 'kyoto');
    final chat = ai.current!;
    expect(ai.canSaveAsNote(chat.messages.first), isFalse);
    expect(ai.canSaveAsNote(answerOf(ai)), isTrue);

    final made = ai.saveAsNote(chat, answerOf(ai));
    expect(made.refused, isNull);
    final note = notes.byId(made.noteId!)!;
    expect(note.title, 'Which tasks are left in this note?');
    expect(note.body, contains('Two are left: a rain jacket and a Suica card'));
    expect(note.body, isNot(contains('evil.example')));
    expect(notes.byId('kyoto')!.body, _kyoto);
  });

  test('New note keeps a stopped answer as it shows, its open marks '
      'closed', () async {
    answered = 'Two are left.';
    final ai = await build();
    await ask(ai, 'Which tasks are left in this note?', noteId: 'kyoto');
    final stopped = KapyMessage(
      id: 'stopped',
      role: KapyRole.assistant,
      text: 'Still to pack: the **rain ja',
      at: DateTime(2026, 12, 5),
      end: KapyEnd.stopped,
    );

    final made = ai.saveAsNote(ai.current!, stopped);
    final body = notes.byId(made.noteId!)!.body;
    expect(body, contains('Still to pack: the rain ja'));
    expect(body, isNot(contains('**')));
  });

  test('New note says why when no note can be made', () async {
    answered = 'Two are left.';
    final ai = await build(canCreate: false);
    await ask(ai, 'Which tasks are left in this note?', noteId: 'kyoto');
    final count = notes.allNotes.length;

    final made = ai.saveAsNote(ai.current!, answerOf(ai));
    expect(made.noteId, isNull);
    expect(made.refused, contains('note limit'));
    expect(notes.allNotes, hasLength(count));

    answered = List.filled(3500, 'A line of an answer, kept short.').join('\n');
    final long = await build();
    await ask(long, 'Which tasks are left in this note?', noteId: 'kyoto');
    expect(
      long.saveAsNote(long.current!, answerOf(long)).refused,
      'This answer is too long for a note.',
    );
    expect(notes.allNotes, hasLength(count));

    final without = await build(library: false);
    expect(without.canSaveAsNote(answerOf(ai)), isFalse);
  });
}

class _NoNative implements MediaNative {
  const _NoNative();

  @override
  Future<List<Uint8List>> videoFrames(
    String path,
    List<double> fractions,
    int maxSide,
  ) async => const [];

  @override
  Future<bool> videoAudio(String path, String outPath) async => false;

  @override
  Future<String?> pdfText(String path, int maxChars) async => null;
}
