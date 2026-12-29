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
  late FutureOr<http.Response> Function(http.Request request)? reply;

  setUp(() async {
    store = MemoryStore();
    notes = await notesWith([noteJson('kyoto', _kyoto)], store: store);
    device = FakeDeviceModel();
    sent = [];
    act = {'reply': 'Done.'};
    answered = 'cloud answer';
    reply = null;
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
    http.Client? client,
  }) async {
    final ai = KapyAiController(
      store: store,
      notes: notes,
      device: device,
      billing: await billingOn(pro: true),
      token: () => 'session-token',
      client:
          client ??
          MockClient((request) async {
            sent.add(request);
            final usage = {
              'used': 3,
              'limit': 500,
              'remaining': 497,
              'resetsAt': testNow
                  .add(const Duration(days: 9))
                  .toIso8601String(),
            };
            if (reply case final reply?) return await reply(request);
            if (request.url.path.endsWith('/ai/act')) {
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
    String? onScreen,
    List<KapyAttachment> attached = const [],
  }) async {
    await ai.ask(question, onScreen: onScreen, attached: attached);
    if (ai.pending is KapyCloudConsent) await ai.proceed();
  }

  group('a rich answer', () {
    test('Kapy AI Cloud is asked for one, each note by its ref, and the '
        'answer keeps the note its link names', () async {
      answered = 'See [your Kyoto list](kapy:n1) and [another](kapy:n5).';
      final ai = await build();
      await ask(ai, 'What do I need for Kyoto?');
      final body = sentBody('/ai/answer');
      expect(body['rich'], 1);
      expect(((body['notes']! as List).first as Map)['ref'], 'n1');
      expect(jsonEncode(body), isNot(contains('"kyoto"')));
      expect(
        answerOf(ai).text,
        'See [your Kyoto list](kapy:note/kyoto) and another.',
      );
      final made = ai.saveAsNote(ai.current!, answerOf(ai));
      final saved = notes.byId(made.noteId)!.body;
      expect(saved, contains('See your Kyoto list and another.'));
      expect(saved, isNot(contains('kapy:')));
    });

    test('a change is never rich, and its note is read unmarked', () async {
      final ai = await build();
      await ask(ai, 'Add an umbrella to this list', onScreen: 'kyoto');
      final body = sentBody('/ai/act');
      expect(body.containsKey('rich'), isFalse);
      expect([
        for (final note in body['notes']! as List) (note as Map)['ref'],
      ], everyElement(isNull));
    });
  });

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
      await ask(ai, question, onScreen: 'budget');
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
        await ask(ai, 'Change the hotel to 120', onScreen: 'budget');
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
    final asking = ask(ai, 'Add passport to the list', onScreen: 'kyoto');
    expect(ai.streamed, isNull);
    await asking;
    expect(writing.hasListener, isFalse);
    expect(device.asked.last.act, isNotNull);
    expect(notes.byId('kyoto')!.body, '$_kyoto\nPassport');
  });

  test('a question with a change word that only asks to know gets its '
      'answer, and is never sent to be made', () async {
    final ai = await build();
    await ask(ai, 'Which tasks are left in this note?', onScreen: 'kyoto');
    await ask(ai, 'What should I add to this list?', onScreen: 'kyoto');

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
    await ask(ai, 'Turn these lines into tasks', onScreen: 'kyoto');

    final body = sentBody('/ai/act');
    expect(body['target'], 0);
    expect(body.containsKey('webSearch'), isFalse);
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
    expect(wash.hold, isFalse, reason: 'a change that searched nothing fades');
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

  test('while searching the web is held, a question that asks to look '
      'something up gets its change from what the model knows, says so, and '
      'sends nothing about searching', () async {
    act['changes'] = [
      {'op': 'append', 'text': 'Cherry blossoms\nUsually early April.'},
    ];
    final ai = await build();
    await ask(
      ai,
      'Research when the cherry blossoms peak and add a section',
      onScreen: 'kyoto',
    );
    expect(ai.pending, isNull);
    expect(sentBody('/ai/act').containsKey('webSearch'), isFalse);
    final answer = answerOf(ai);
    expect(answer.act!.status, KapyActStatus.applied);
    expect(answer.act!.sources, isEmpty);
    expect(answer.web, isNull);
    expect(answer.leftOut, [
      'Nothing was looked up online. This comes from what Kapy AI already '
          'knows.',
    ]);
    expect(notes.byId('kyoto')!.body, contains('Usually early April.'));
  });

  group('searching the web', () {
    setUp(() => kapyAiResearch = true);
    tearDown(() => kapyAiResearch = false);

    const pena = 'Pena Palace opening hours Monday';
    final usage = {
      'used': 3,
      'limit': 500,
      'remaining': 497,
      'resetsAt': testNow.add(const Duration(days: 9)).toIso8601String(),
    };
    late List<Map<String, Object?>> asked;

    setUp(() => asked = []);

    http.Response json(Map<String, Object?> body) => http.Response.bytes(
      utf8.encode(jsonEncode(body)),
      200,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

    /// Kapy AI Cloud writing its answer as [events], and its usage whole.
    MockClient writing(
      StreamController<List<int>> events, {
      List<Map<String, Object?>>? log,
    }) => MockClient.streaming((request, body) async {
      if (!request.url.path.endsWith('/ai/answer')) {
        return http.StreamedResponse(
          Stream.value(utf8.encode(jsonEncode(usage))),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      final sent = await body.bytesToString();
      log?.add(jsonDecode(sent) as Map<String, Object?>);
      return http.StreamedResponse(
        events.stream,
        200,
        headers: {'content-type': 'text/event-stream; charset=utf-8'},
      );
    });

    /// The server: the notice for a device that hasn't agreed, and
    /// otherwise [then] for what was sent.
    void server(Map<String, Object?> Function(Map<String, Object?> sent) then) {
      reply = (request) {
        final sent = jsonDecode(request.body) as Map<String, Object?>;
        asked.add(sent);
        if (sent['webSearch'] == 'ask') {
          return json({
            'ask': {
              'words': [pena],
            },
          });
        }
        return json({...then(sent), 'usage': usage});
      };
    }

    Map<String, Object?> settings() =>
        (store.data['kapyAi.v1'] as Map?)?.cast<String, Object?>() ?? {};

    test(
      'a new device asks first, sending nothing to be searched; Search '
      'remembers it and asks the same question again with those words',
      () async {
        server(
          (_) => {
            'answer': 'Yes, every day.',
            'credits': 3,
            'searched': {
              'words': [pena],
              'sources': [
                {
                  'url': 'https://www.parquesdesintra.pt/en/',
                  'title': 'Parques',
                },
                {'url': 'http://plain.example/', 'title': 'Not safe to open'},
              ],
            },
          },
        );
        final ai = await build();
        await ask(ai, 'Is Pena Palace open on Mondays?');

        expect(ai.pending, isA<KapyWebSearchAsk>());
        final notice = ai.pending! as KapyWebSearchAsk;
        expect(notice.words, [pena]);
        expect(notice.change, isFalse);
        expect(ai.current!.messages.last.role, KapyRole.user);
        expect(asked.single['webSearch'], 'ask');
        expect(asked.single.containsKey('searchFor'), isFalse);

        await ai.proceed();
        expect(settings()['webSearchAgreed'], isTrue);
        expect(asked.last['webSearch'], 'on');
        expect(asked.last['searchFor'], [pena]);
        expect(asked.last['question'], asked.first['question']);
        final answer = answerOf(ai);
        expect(answer.text, 'Yes, every day.');
        expect(answer.credits, 3);
        expect(
          answer.web,
          const KapyWeb(
            status: KapyWebStatus.searched,
            words: [pena],
            sources: [
              (url: 'https://www.parquesdesintra.pt/en/', title: 'Parques'),
            ],
          ),
        );
        expect(ai.pending, isNull);

        // Agreed once: the next question lets the model decide, unasked.
        await ask(ai, 'And on Tuesdays?');
        expect(ai.pending, isNull);
        expect(asked.last['webSearch'], 'on');
        expect(asked.last.containsKey('searchFor'), isFalse);
        // The follow-up carries what the answer before it searched.
        final turns = (asked.last['history']! as List).cast<Map>();
        expect(turns.first.containsKey('searched'), isFalse);
        expect(turns.last['role'], 'assistant');
        expect(turns.last['searched'], {
          'words': [pena],
          'sources': [
            {'url': 'https://www.parquesdesintra.pt/en/', 'title': 'Parques'},
          ],
        });
      },
    );

    test('Answer without searching asks again with searching off, says '
        'nothing of it being off, and the next question asks again', () async {
      server(
        (_) => {
          'answer': 'As far as I know, it opens every day.',
          'credits': 1,
          'notSearched': {
            'words': [pena],
            'because': 'off',
          },
        },
      );
      final ai = await build();
      await ask(ai, 'Is Pena Palace open on Mondays?');
      expect(ai.pending, isA<KapyWebSearchAsk>());

      await ai.answerWithoutSearching();
      expect(asked.last['webSearch'], 'off');
      expect(asked.last.containsKey('searchFor'), isFalse);
      expect(answerOf(ai).text, 'As far as I know, it opens every day.');
      expect(answerOf(ai).web, isNull);
      expect(settings()['webSearchAgreed'], isNot(true));

      await ask(ai, 'Is it open on Tuesdays?');
      expect(asked.last['webSearch'], 'ask');
      expect(ai.pending, isA<KapyWebSearchAsk>());
    });

    test('agreed already, a search on words from the notes still asks; Search '
        'sends those words with the mark, and Answer without searching answers '
        'without, '
        'leaving the setting as it is', () async {
      store.data['kapyAi.v1'] = {
        'cloudLookupsConsent': true,
        'webSearchAgreed': true,
      };
      const flat = 'Rua dos Remédios 41 Lisbon tram';
      reply = (request) {
        final sent = jsonDecode(request.body) as Map<String, Object?>;
        asked.add(sent);
        if (sent['webSearch'] == 'on' && sent['searchAgreed'] == null) {
          return json({
            'ask': {
              'words': [flat],
              'fromNotes': ['Rua dos Remédios 41'],
              'agreed': 'mark.7',
            },
          });
        }
        return json({'answer': 'Take tram 28.', 'credits': 3, 'usage': usage});
      };
      final ai = await build();
      await ask(ai, 'Which tram goes to our flat?');
      final notice = ai.pending! as KapyWebSearchAsk;
      expect(notice.words, [flat]);
      expect(notice.fromNotes, ['Rua dos Remédios 41']);
      expect(notice.first, isFalse);
      await ai.proceed();
      expect(asked.last['webSearch'], 'on');
      expect(asked.last['searchFor'], [flat]);
      expect(asked.last['searchAgreed'], 'mark.7');
      expect(answerOf(ai).text, 'Take tram 28.');

      await ask(ai, 'And back to the station?');
      expect(ai.pending, isA<KapyWebSearchAsk>());
      await ai.answerWithoutSearching();
      expect(asked.last['webSearch'], 'off');
      expect(asked.last.containsKey('searchAgreed'), isFalse);
      expect(ai.webSearch, isTrue);
      expect(settings()['webSearchAgreed'], isTrue);
    });

    test(
      'a first search on words from the notes is one card, and Search '
      'there agrees for the device and sends the words and the mark',
      () async {
        store.data['kapyAi.v1'] = {'cloudLookupsConsent': true};
        const dinner = 'Bombay Canteen opening hours Friday';
        reply = (request) {
          final sent = jsonDecode(request.body) as Map<String, Object?>;
          asked.add(sent);
          if (sent['webSearch'] == 'ask') {
            return json({
              'ask': {
                'words': [dinner],
                'fromNotes': ['Bombay Canteen'],
                'agreed': 'mark.9',
              },
            });
          }
          return json({
            'answer': 'Till midnight.',
            'credits': 3,
            'usage': usage,
          });
        };
        final ai = await build();
        await ask(ai, 'Is it open late on Fridays?');
        final notice = ai.pending! as KapyWebSearchAsk;
        expect(notice.first, isTrue);
        expect(notice.fromNotes, ['Bombay Canteen']);
        await ai.proceed();
        expect(settings()['webSearchAgreed'], isTrue);
        expect(asked.last['webSearch'], 'on');
        expect(asked.last['searchFor'], [dinner]);
        expect(asked.last['searchAgreed'], 'mark.9');
        expect(answerOf(ai).text, 'Till midnight.');
      },
    );

    test('with the switch off it sends off, never asks, and the answer says '
        'searching is off', () async {
      server(
        (_) => {
          'answer': 'I can’t check this live.',
          'credits': 1,
          'notSearched': {
            'words': [pena],
            'because': 'off',
          },
        },
      );
      final ai = await build();
      expect(ai.webSearch, isTrue, reason: 'on by default');
      ai.webSearch = false;
      expect(settings()['webSearch'], isFalse);
      await ask(ai, 'Is Pena Palace open on Mondays?');

      expect(ai.pending, isNull);
      expect(asked.single['webSearch'], 'off');
      expect(
        answerOf(ai).web,
        const KapyWeb(status: KapyWebStatus.off, words: [pena]),
      );

      ai.webSearch = true;
      expect(settings()['webSearch'], isTrue);
    });

    test('too few credits says so; unavailable says nothing', () async {
      store.data['kapyAi.v1'] = {
        'cloudLookupsConsent': true,
        'webSearchAgreed': true,
      };
      var because = 'credits';
      server(
        (_) => {
          'answer': 'Early March in Lisbon is mild.',
          'credits': 1,
          'notSearched': {'words': <String>[], 'because': because},
        },
      );
      final ai = await build();
      await ask(ai, 'What will the weather be on my Lisbon trip?');
      expect(asked.last['webSearch'], 'on');
      expect(answerOf(ai).web, const KapyWeb(status: KapyWebStatus.credits));

      because = 'unavailable';
      await ask(ai, 'And in April?');
      expect(answerOf(ai).web, isNull);
    });

    test('a change asks first with Change without searching, shows what it '
        'searches while it works, lists its sites on the change and keeps '
        'what it added marked', () async {
      const visa = 'Portugal Schengen visa Indian citizens';
      const documents = 'Schengen visa documents VFS India';
      final held = Completer<void>();
      reply = (request) async {
        final sent = jsonDecode(request.body) as Map<String, Object?>;
        asked.add(sent);
        if (sent['webSearch'] == 'ask') {
          return json({
            'ask': {
              'words': [visa, documents],
            },
          });
        }
        await held.future;
        return json({
          'reply': 'Added the visa rules to this note, from 1 site.',
          'changes': [
            {
              'op': 'append',
              'text':
                  'Visa\nIndian passport holders need a Schengen visa.\n'
                  'Sources: vfsglobal.com',
            },
          ],
          'sources': ['https://www.vfsglobal.com/'],
          'credits': 5,
          'usage': usage,
          'searched': {
            'words': [visa, documents],
            'sources': [
              {'url': 'https://www.vfsglobal.com/', 'title': 'VFS'},
            ],
          },
        });
      };
      final ai = await build();
      await ask(ai, 'Look up the visa rules and add them', onScreen: 'kyoto');
      expect(sentBody('/ai/act')['webSearch'], 'ask');
      expect((ai.pending! as KapyWebSearchAsk).change, isTrue);

      final searching = ai.proceed();
      await pumpEventQueue();
      expect(ai.searching, [
        (words: visa, done: false),
        (words: documents, done: false),
      ]);
      expect(sentBody('/ai/act')['searchFor'], [visa, documents]);
      held.complete();
      await searching;

      expect(ai.searching, isEmpty);
      final answer = answerOf(ai);
      expect(answer.credits, 5);
      expect(answer.act!.status, KapyActStatus.applied);
      expect(answer.act!.sources, ['https://www.vfsglobal.com/']);
      expect(answer.web!.words, [visa, documents]);
      expect(answer.web!.sources, [
        (url: 'https://www.vfsglobal.com/', title: 'VFS'),
      ]);
      expect(answer.pages, ['https://www.vfsglobal.com/']);
      final wash = ChangeWash.latest.value!;
      expect(wash.hold, isTrue);
      expect(
        wash.ranges.map((range) => range.textInside(wash.body)).join(),
        contains('Schengen visa'),
      );
      expect(ai.linkSources(ai.current!, answer), contains('vfsglobal.com'));
    });

    group('as an answer is written', () {
      String event(String name, Object data) =>
          'event: $name\ndata: ${jsonEncode(data)}\n\n';

      Future<(KapyAiController, StreamController<List<int>>)>
      streaming() async {
        store.data['kapyAi.v1'] = {
          'cloudLookupsConsent': true,
          'webSearchAgreed': true,
        };
        final events = StreamController<List<int>>();
        final ai = await build(client: writing(events, log: asked));
        return (ai, events);
      }

      test('each search shows as it starts, and is done once the next one '
          'starts or the answer does', () async {
        final (ai, events) = await streaming();
        final asking = ai.ask('Is Pena Palace open on Mondays?');
        await pumpEventQueue();
        expect(asked.single['webSearch'], 'on');

        events.add(
          utf8.encode(
            event('search', {
              'words': [pena],
            }),
          ),
        );
        await pumpEventQueue();
        expect(ai.searching, [(words: pena, done: false)]);

        events.add(
          utf8.encode(
            event('search', {
              'words': ['Pena Palace tickets'],
            }),
          ),
        );
        await pumpEventQueue();
        expect(ai.searching, [
          (words: pena, done: true),
          (words: 'Pena Palace tickets', done: false),
        ]);

        events.add(utf8.encode(event('delta', {'text': 'Yes.'})));
        await pumpEventQueue();
        expect(ai.searching.every((line) => line.done), isTrue);

        events.add(
          utf8.encode(
            event('done', {
              'answer': 'Yes.',
              'credits': 3,
              'usage': usage,
              'searched': {
                'words': [pena, 'Pena Palace tickets'],
                'sources': <Object>[],
              },
            }),
          ),
        );
        await events.close();
        await asking;
        expect(ai.searching, isEmpty);
        expect(
          answerOf(ai).web,
          const KapyWeb(
            status: KapyWebStatus.searched,
            words: [pena, 'Pena Palace tickets'],
          ),
          reason: 'nothing found',
        );
      });

      test('the notice ends the stream, and what came before it is no '
          'answer', () async {
        store.data['kapyAi.v1'] = {'cloudLookupsConsent': true};
        final events = StreamController<List<int>>();
        final ai = await build(client: writing(events));
        final asking = ai.ask('Is Pena Palace open on Mondays?');
        await pumpEventQueue();
        events
          ..add(utf8.encode(event('delta', {'text': 'Let me'})))
          ..add(
            utf8.encode(
              event('ask', {
                'ask': {
                  'words': [pena],
                },
              }),
            ),
          );
        await events.close();
        await asking;
        expect(ai.pending, isA<KapyWebSearchAsk>());
        expect(ai.streamed, isNull);
        expect(ai.current!.messages.last.role, KapyRole.user);
      });
    });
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
      store.data['kapyAi.v1'] = {'cloudLookupsConsent': true};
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
    await ask(ai, 'When do we fly?', onScreen: 'kyoto');
    expect(sent.where((r) => r.url.path.endsWith('/ai/act')), isEmpty);
    expect(answerOf(ai).text, 'cloud answer');
    expect(answerOf(ai).act, isNull);
  });

  test('a build without a library answers a change in words', () async {
    final ai = await build(library: false);
    await ask(ai, 'Turn these lines into tasks', onScreen: 'kyoto');
    expect(sent.where((r) => r.url.path.endsWith('/ai/act')), isEmpty);
    expect(answerOf(ai).act, isNull);
    expect(notes.byId('kyoto')!.body, _kyoto);
  });

  test("the device's model only adds, and never searches the web", () async {
    device.reply = jsonEncode({
      'reply': 'Done.',
      'changes': [
        {'op': 'replace', 'quote': 'Suica card', 'text': 'Buy a Suica card'},
      ],
    });
    final ai = await build(cloud: false);
    await ask(ai, 'Research and fix the Suica line', onScreen: 'kyoto');
    expect(device.asked.last.webSearch, isNull);
    expect(notes.byId('kyoto')!.body, _kyoto);
    expect(answerOf(ai).act, isNull);
    expect(answerOf(ai).text, contains('can only add to notes'));

    device.reply = jsonEncode({
      'reply': 'Added.',
      'changes': [
        {'op': 'append', 'text': 'Passport'},
      ],
    });
    await ask(ai, 'Add passport to the list', onScreen: 'kyoto');
    expect(notes.byId('kyoto')!.body, '$_kyoto\nPassport');
    expect(answerOf(ai).act!.added, 1);
    expect(answerOf(ai).leftOut, isEmpty);

    await ask(ai, 'Look up opening hours and add them', onScreen: 'kyoto');
    expect(answerOf(ai).leftOut, [
      'Nothing was looked up online. This comes from what Kapy AI already '
          'knows.',
    ], reason: 'searching the web is held');
  });

  test('a new note nobody asked for waits for Apply, and Undo puts it in '
      'Recently deleted', () async {
    act['newNote'] = {'title': 'Packing', 'body': 'Passport\nAdapter'};
    final ai = await build();
    final before = notes.allNotes.length;
    await ask(ai, 'Add a packing list', onScreen: 'kyoto');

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
    await ask(ai, 'Clean up this note', onScreen: 'kyoto');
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
    await ask(ai, 'Update the jacket line', onScreen: 'kyoto');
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
      await ask(ai, 'Turn these lines into tasks', onScreen: 'kyoto');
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
    await ask(ai, 'Change the hotel line', onScreen: 'kyoto');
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
    await ask(ai, 'Which tasks are left\nin this note?', onScreen: 'kyoto');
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
    await ask(ai, 'Which tasks are left in this note?', onScreen: 'kyoto');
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
    await ask(ai, 'Which tasks are left in this note?', onScreen: 'kyoto');
    final count = notes.allNotes.length;

    final made = ai.saveAsNote(ai.current!, answerOf(ai));
    expect(made.noteId, isNull);
    expect(made.refused, contains('note limit'));
    expect(notes.allNotes, hasLength(count));

    answered = List.filled(3500, 'A line of an answer, kept short.').join('\n');
    final long = await build();
    await ask(long, 'Which tasks are left in this note?', onScreen: 'kyoto');
    expect(
      long.saveAsNote(long.current!, answerOf(long)).refused,
      'This answer is too long for a note.',
    );
    expect(notes.allNotes, hasLength(count));

    final without = await build(library: false);
    expect(without.canSaveAsNote(answerOf(ai)), isFalse);
  });
  group('a change with nothing tagged', () {
    const repairs = 'Home repairs\nGeyser leaks';
    const grocery = 'Grocery list\nMilk\nEggs';

    setUp(() async {
      store = MemoryStore();
      notes = await notesWith([
        noteJson('kyoto', _kyoto),
        noteJson('repairs', repairs),
        noteJson('grocery', grocery),
      ], store: store);
    });

    List<Object?> sentTitles(String path) => [
      for (final note in sentBody(path)['notes']! as List)
        (note as Map)['title'],
    ];

    test('goes to the open note, which is the only note sent, and Undo takes '
        'it back', () async {
      act['changes'] = [
        {'op': 'append', 'text': 'Passport'},
      ];
      final ai = await build();
      final before = notes.allNotes.length;
      await ask(ai, 'add passport', onScreen: 'kyoto');

      expect(sentTitles('/ai/act'), ['Kyoto in April']);
      expect(sentBody('/ai/act')['target'], 0);
      expect(
        sentBody('/ai/act')['question'],
        'About the note "Kyoto in April":\nadd passport',
      );
      expect(notes.byId('kyoto')!.body, '$_kyoto\nPassport');
      expect(notes.byId('repairs')!.body, repairs);
      expect(notes.allNotes.length, before, reason: 'no new note');
      final answer = answerOf(ai);
      expect(answer.act!.noteId, 'kyoto');
      expect(answer.act!.newNoteId, isNull);
      ai.undo(answer);
      expect(notes.byId('kyoto')!.body, _kyoto);
    });

    test(
      'goes to the note the words name, and the open note is not sent',
      () async {
        act['changes'] = [
          {'op': 'append', 'text': 'Call the electrician'},
        ];
        final ai = await build();
        await ask(
          ai,
          "add 'call the electrician' to my home repairs note",
          onScreen: 'kyoto',
        );

        expect(sentTitles('/ai/act'), ['Home repairs']);
        expect(sentBody('/ai/act')['target'], 0);
        expect(notes.byId('repairs')!.body, '$repairs\nCall the electrician');
        expect(notes.byId('kyoto')!.body, _kyoto);
        final answer = answerOf(ai);
        expect(answer.act!.noteId, 'repairs');
        ai.undo(answer);
        expect(notes.byId('repairs')!.body, repairs);
      },
    );

    test('a quote from another note\'s words never moves it there', () async {
      act['changes'] = [
        {'op': 'append', 'text': 'Grocery list'},
      ];
      final ai = await build();
      await ask(ai, "add 'grocery list' as a line", onScreen: 'kyoto');
      expect(sentTitles('/ai/act'), ['Kyoto in April']);
      expect(notes.byId('kyoto')!.body, '$_kyoto\nGrocery list');
      expect(notes.byId('grocery')!.body, grocery);
    });

    test('a note picked with @ is the one changed', () async {
      act['changes'] = [
        {'op': 'append', 'text': 'Bread'},
      ];
      final ai = await build();
      await ai.ask(
        'add bread',
        onScreen: 'kyoto',
        mentions: const [
          KapyMention(
            kind: KapyMentionKind.note,
            id: 'grocery',
            label: 'Grocery list',
          ),
        ],
      );
      if (ai.pending is KapyCloudConsent) await ai.proceed();
      expect(sentTitles('/ai/act'), ['Grocery list']);
      expect(notes.byId('grocery')!.body, '$grocery\nBread');
      expect(notes.byId('kyoto')!.body, _kyoto);
    });

    test('with no note open and none named, the change is a new note, as '
        'before', () async {
      act['changes'] = [];
      act['newNote'] = {'title': 'Packing', 'body': 'Passport'};
      final ai = await build();
      final before = notes.allNotes.length;
      await ask(ai, 'write a packing list for Jaipur');
      expect(sentBody('/ai/act')['target'], isNull);
      final answer = answerOf(ai);
      expect(answer.act!.newNoteId, isNotNull);
      expect(notes.allNotes.length, before + 1);
    });

    test('a note hidden while it is being changed is left alone', () async {
      act['changes'] = [
        {'op': 'append', 'text': 'Passport'},
      ];
      reply = (request) async {
        notes.hide('kyoto');
        return http.Response(
          jsonEncode({
            ...act,
            'usage': {
              'used': 3,
              'limit': 500,
              'remaining': 497,
              'resetsAt': testNow
                  .add(const Duration(days: 9))
                  .toIso8601String(),
            },
            'credits': 1,
          }),
          200,
        );
      };
      final ai = await build();
      await ask(ai, 'add passport', onScreen: 'kyoto');
      expect(notes.byId('kyoto')!.body, _kyoto);
      expect(answerOf(ai).act?.noteId, isNot('kyoto'));
    });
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
