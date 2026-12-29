import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kapy_notes/ai/answer_engine.dart';
import 'package:kapy_notes/ai/answer_handles.dart';
import 'package:kapy_notes/ai/cloud_client.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/ai/lookups.dart';
import 'package:kapy_notes/ai/posts.dart';
import 'package:kapy_notes/ai/retrieval.dart';
import 'package:kapy_notes/calc/engine.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/mcp/mcp_library.dart';
import 'package:kapy_notes/sync/sync_api.dart';

import 'ai_fakes.dart';

void main() {
  final resetsAt = testNow.add(const Duration(days: 14));
  final usage = {
    'used': 10,
    'limit': 500,
    'remaining': 490,
    'resetsAt': resetsAt.toUtc().toIso8601String(),
  };
  final request = AnswerRequest(
    question: 'Lisbon?',
    notes: [
      ReadNote(
        id: 'never-sent',
        title: 'Trip',
        text: 'Lisbon flights',
        edited: DateTime.utc(2026, 11, 2),
      ),
    ],
    history: [
      KapyMessage(
        id: 'm',
        role: KapyRole.user,
        text: 'Earlier',
        at: DateTime.utc(2026),
      ),
    ],
    today: DateTime(2026, 11, 17),
  );

  // ENETUNREACH and ECONNREFUSED as the test's own system numbers them.
  final windows = Platform.isWindows;
  final apple = Platform.isMacOS;
  final noRoute = windows ? 10051 : (apple ? 51 : 101);
  final refused = windows ? 10061 : (apple ? 61 : 111);

  KapyCloudClient client(
    http.Response Function(http.Request) answer, {
    List<http.Request>? log,
    String? token = 'tok',
  }) => KapyCloudClient(
    baseUrl: Uri.parse('https://api.test/'),
    token: () => token,
    client: MockClient((request) async {
      log?.add(request);
      return answer(request);
    }),
  );

  test('200 sends the contract and reads the answer and usage', () async {
    final log = <http.Request>[];
    final cloud = client(
      (_) =>
          http.Response(jsonEncode({'answer': ' Yes. ', 'usage': usage}), 200),
      log: log,
    );
    expect(await cloud.answer(KapyModel.cloud, request), 'Yes.');
    expect(cloud.usage!.remaining, 490);
    final sent = log.single;
    expect(sent.method, 'POST');
    expect(sent.url.toString(), 'https://api.test/ai/answer');
    expect(sent.headers['authorization'], 'Bearer tok');
    expect(sent.headers[protocolHeader], '$protocolVersion');
    expect(jsonDecode(sent.body), {
      'question': 'Lisbon?',
      'notes': [
        {
          'title': 'Trip',
          'text': 'Lisbon flights',
          'edited': '2026-11-02T00:00:00.000Z',
        },
      ],
      'history': [
        {'role': 'user', 'text': 'Earlier'},
      ],
    });
  });

  group('a rich answer', () {
    AnswerRequest rich() => AnswerRequest(
      question: request.question,
      notes: [
        ...request.notes,
        ReadNote(
          id: '',
          title: 'Attached: Lease.txt',
          text: '[File m1 "Lease.txt"]',
          edited: DateTime.utc(2026, 11, 2),
        ),
      ],
      history: request.history,
      today: request.today,
      handles: AnswerHandles(),
    );

    Future<Map<String, Object?>> sent(
      Future<void> Function(KapyCloudClient cloud) ask,
    ) async {
      final log = <http.Request>[];
      final cloud = client(
        (_) =>
            http.Response(jsonEncode({'answer': 'Yes.', 'usage': usage}), 200),
        log: log,
      );
      await ask(cloud);
      return jsonDecode(log.single.body) as Map<String, Object?>;
    }

    test('a streamed answer asks for one, and each note goes with its ref, '
        'never its id', () async {
      final body = await sent(
        (cloud) => cloud.stream(KapyModel.cloud, rich()).join(),
      );
      expect(body['rich'], 1);
      final notes = (body['notes']! as List).cast<Map<String, Object?>>();
      expect(notes.first['ref'], 'n1');
      expect(notes.last.containsKey('ref'), isFalse);
      expect(jsonEncode(body), isNot(contains('never-sent')));
      expect(body.containsKey('lookups'), isFalse);
    });

    test('without handles, or for the whole answer at once, it is as '
        'before', () async {
      for (final body in [
        await sent((cloud) => cloud.stream(KapyModel.cloud, request).join()),
        await sent((cloud) => cloud.answer(KapyModel.cloud, rich())),
      ]) {
        expect(body.containsKey('rich'), isFalse);
        expect([
          for (final note in body['notes']! as List) (note as Map)['ref'],
        ], everyElement(isNull));
      }
    });
  });

  test('usage', () async {
    final log = <http.Request>[];
    final cloud = client(
      (_) => http.Response(jsonEncode(usage), 200),
      log: log,
    );
    final read = await cloud.fetchUsage();
    expect(read.remaining, 490);
    expect(read.limit, 500);
    expect(read.resetsAt, resetsAt);
    expect(log.single.url.path, '/ai/usage');
  });

  test('402 is Pro only', () async {
    final cloud = client((_) => http.Response('{"error":"pro-required"}', 402));
    expect(
      () => cloud.answer(KapyModel.cloud, request),
      throwsA(isA<AnswerProNeeded>()),
    );
  });

  test(
    '401 asks for a sign-in, and 426 for an update a retry cannot bring',
    () async {
      expect(
        () => client(
          (_) => http.Response('{"error":"unauthorized"}', 401),
        ).answer(KapyModel.cloud, request),
        throwsA(isA<AnswerSignInNeeded>()),
      );
      expect(
        () => client(
          (_) => http.Response('{}', 426),
        ).answer(KapyModel.cloud, request),
        throwsA(isA<AnswerFailed>().having((e) => e.retry, 'retry', isFalse)),
      );
    },
  );

  test("a 401 that isn't the server's own is tried again", () async {
    expect(
      () => client(
        (_) => http.Response('<html>Sign in to the Wi-Fi</html>', 401),
      ).answer(KapyModel.cloud, request),
      throwsA(isA<AnswerFailed>().having((e) => e.retry, 'retry', isTrue)),
    );
  });

  test('429 is the limit, with its usage', () async {
    final cloud = client(
      (_) => http.Response(
        jsonEncode({
          'error': 'limit reached',
          'usage': {...usage, 'remaining': 0},
        }),
        429,
      ),
    );
    await expectLater(
      cloud.answer(KapyModel.cloud, request),
      throwsA(
        isA<AnswerLimitReached>().having(
          (e) => e.usage.remaining,
          'remaining',
          0,
        ),
      ),
    );
    expect(cloud.usage!.remaining, 0);
  });

  test('429 going too fast says how long to wait, and is no limit', () async {
    for (final (headers, body, wait) in [
      (
        {'retry-after': '7'},
        {'error': 'too many requests', 'retryAfter': 7},
        7,
      ),
      (<String, String>{}, {'error': 'too many requests', 'retryAfter': 3}, 3),
    ]) {
      final cloud = client(
        (_) => http.Response(jsonEncode(body), 429, headers: headers),
      );
      await expectLater(
        cloud.answer(KapyModel.cloud, request),
        throwsA(
          isA<AnswerTooFast>()
              .having((e) => e.wait, 'wait', Duration(seconds: wait))
              .having((e) => e.retry, 'retry', isTrue),
        ),
      );
      expect(cloud.usage, isNull);
    }
    await expectLater(
      client(
        (_) => http.Response('{"error":"too many requests"}', 429),
      ).answer(KapyModel.cloud, request),
      throwsA(isNot(isA<AnswerTooFast>())),
    );
  });

  test('503 and 502 fail with a sentence', () async {
    for (final status in [503, 502, 500]) {
      final cloud = client((_) => http.Response('{"error":"x"}', status));
      await expectLater(
        cloud.answer(KapyModel.cloud, request),
        throwsA(isA<AnswerFailed>()),
      );
    }
  });

  test('no network is offline', () async {
    for (final error in [
      const SocketException("Failed host lookup: 'api.test'"),
      SocketException('No route', osError: OSError('No route', noRoute)),
    ]) {
      final cloud = client((_) => throw error);
      await expectLater(
        cloud.answer(KapyModel.cloud, request),
        throwsA(isA<AnswerOffline>()),
      );
    }
  });

  test('a server that refuses, drops or is too slow is unreachable, '
      'not offline', () async {
    for (final error in [
      SocketException('Refused', osError: OSError('Refused', refused)),
      http.ClientException('Connection closed before full header was received'),
      const HandshakeException('bad certificate'),
    ]) {
      final cloud = client((_) => throw error);
      await expectLater(
        cloud.answer(KapyModel.cloud, request),
        throwsA(isA<AnswerUnreachable>()),
      );
    }
    final slow = KapyCloudClient(
      baseUrl: Uri.parse('https://api.test/'),
      token: () => 'tok',
      client: MockClient((_) => Completer<http.Response>().future),
      timeout: const Duration(milliseconds: 10),
    );
    await expectLater(
      slow.answer(KapyModel.cloud, request),
      throwsA(isA<AnswerUnreachable>()),
    );
  });

  test('signed out sends nothing', () async {
    final log = <http.Request>[];
    final cloud = client(
      (_) => http.Response('{}', 200),
      log: log,
      token: null,
    );
    await expectLater(
      cloud.answer(KapyModel.cloud, request),
      throwsA(isA<AnswerSignInNeeded>()),
    );
    expect(log, isEmpty);
  });

  group('a change', () {
    final acting = AnswerRequest(
      question: 'Add a packing list',
      notes: request.notes,
      history: const [],
      today: request.today,
      act: (target: 0, markdownNote: true, actions: const []),
    );

    test(
      'goes to ai/act with what it may do, and reads the change back',
      () async {
        final log = <http.Request>[];
        final cloud = client(
          (_) => http.Response(
            jsonEncode({
              'reply': 'Added.',
              'changes': [
                {'op': 'append', 'text': 'Passport'},
              ],
              'sources': ['https://example.org/'],
              'credits': 4,
              'usage': usage,
              'answer': 'not read',
            }),
            200,
          ),
          log: log,
        );
        final text = await cloud.answer(KapyModel.cloud, acting);
        expect(log.single.url.toString(), 'https://api.test/ai/act');
        final sent = jsonDecode(log.single.body) as Map;
        expect(sent['target'], 0);
        expect(sent['markdownNote'], isTrue);
        expect(sent.containsKey('research'), isFalse);
        expect(sent.containsKey('webSearch'), isFalse);
        expect(sent['question'], 'Add a packing list');
        expect(jsonDecode(text), {
          'reply': 'Added.',
          'changes': [
            {'op': 'append', 'text': 'Passport'},
          ],
          'sources': ['https://example.org/'],
        });
        expect(cloud.credits, 4);
      },
    );

    test('without a reply is a broken answer', () async {
      final cloud = client(
        (_) =>
            http.Response(jsonEncode({'answer': 'Yes', 'usage': usage}), 200),
      );
      expect(
        cloud.answer(KapyModel.cloud, acting),
        throwsA(isA<AnswerFailed>()),
      );
    });
  });

  group('a post (KAP-1079)', () {
    late KapyLookups lookups;

    setUp(() async {
      final notes = NotesStore(MemoryStore(), now: () => testNow);
      await notes.load();
      lookups = KapyLookups(
        library: McpLibrary(notes: notes, engine: () => CalcEngine()),
        chats: () => const [],
        now: () => testNow,
        engine: () => CalcEngine(),
      );
    });

    AnswerRequest posting(
      KapyWebSearch? web, {
      AnswerHandles? handles,
      PostNetwork post = PostNetwork.x,
    }) => AnswerRequest(
      question: postQuestion,
      notes: request.notes,
      today: request.today,
      handles: handles ?? AnswerHandles(),
      post: post,
      webSearch: web,
      searchFor: const ['Pena Palace opening hours'],
      searchAgreed: 'mark.1234',
      lookups: lookups,
    );

    Future<Map<String, Object?>> sent(AnswerRequest asked) async {
      final log = <http.Request>[];
      final cloud = client(
        (_) =>
            http.Response(jsonEncode({'answer': 'Yes.', 'usage': usage}), 200),
        log: log,
      );
      await cloud.stream(KapyModel.cloud, asked).join();
      return jsonDecode(log.single.body) as Map<String, Object?>;
    }

    test('goes rich, with its network, and never with lookups or a search, '
        'whatever the search mode, off included', () async {
      for (final web in [null, ...KapyWebSearch.values]) {
        final body = await sent(posting(web));
        expect(body['post'], 'x', reason: '$web');
        expect(body['rich'], 1, reason: '$web');
        for (final key in [
          'webSearch',
          'searchFor',
          'searchAgreed',
          'lookups',
          'library',
          'rounds',
        ]) {
          expect(body.containsKey(key), isFalse, reason: '$key with $web');
        }
      }
    });

    test('names each network as the contract does', () async {
      for (final network in PostNetwork.values) {
        expect(
          (await sent(posting(null, post: network)))['post'],
          network.wire,
        );
      }
    });

    test(
      'the same request without a post still searches and looks up',
      () async {
        final body = await sent(
          AnswerRequest(
            question: request.question,
            notes: request.notes,
            today: request.today,
            handles: AnswerHandles(),
            webSearch: KapyWebSearch.on,
            searchFor: const ['Pena Palace opening hours'],
            lookups: lookups,
          ),
        );
        expect(body.containsKey('post'), isFalse);
        expect(body['webSearch'], 'on');
        expect(body['searchFor'], ['Pena Palace opening hours']);
        expect(body['lookups'], 1);
      },
    );
  });

  group('searching the web', () {
    const pena = 'Pena Palace opening hours Monday';

    AnswerRequest asking(
      KapyWebSearch? web, {
      List<String> searchFor = const [],
      ActRequest? act,
    }) => AnswerRequest(
      question: request.question,
      notes: request.notes,
      history: request.history,
      today: request.today,
      act: act,
      webSearch: web,
      searchFor: searchFor,
    );

    test('each mode is sent as it is, the agreed words only with on, and '
        'nothing at all for a request that says none', () async {
      final log = <http.Request>[];
      final cloud = client(
        (_) =>
            http.Response(jsonEncode({'answer': 'Yes', 'usage': usage}), 200),
        log: log,
      );
      Future<Map<String, Object?>> sent(AnswerRequest asked) async {
        await cloud.answer(KapyModel.cloud, asked);
        return jsonDecode(log.last.body) as Map<String, Object?>;
      }

      final none = await sent(asking(null, searchFor: [pena]));
      expect(none.containsKey('webSearch'), isFalse);
      expect(none.containsKey('searchFor'), isFalse);
      expect((await sent(asking(KapyWebSearch.off)))['webSearch'], 'off');
      final ask = await sent(asking(KapyWebSearch.ask, searchFor: [pena]));
      expect(ask['webSearch'], 'ask');
      expect(ask.containsKey('searchFor'), isFalse);
      final on = await sent(asking(KapyWebSearch.on, searchFor: [pena]));
      expect(on['webSearch'], 'on');
      expect(on['searchFor'], [pena]);
      expect(
        (await sent(asking(KapyWebSearch.on))).containsKey('searchFor'),
        isFalse,
      );
    });

    test('the notice stops an answer and a change alike, with the words, '
        'and nothing is taken', () async {
      final cloud = client(
        (_) => http.Response(
          jsonEncode({
            'ask': {
              'words': [pena, 'x' * 140],
            },
          }),
          200,
        ),
      );
      await expectLater(
        cloud.answer(KapyModel.cloud, asking(KapyWebSearch.ask)),
        throwsA(
          isA<AnswerSearchAsk>()
              .having((ask) => ask.words, 'words', [pena, 'x' * 100])
              .having((ask) => ask.change, 'change', isFalse),
        ),
      );
      await expectLater(
        cloud.answer(
          KapyModel.cloud,
          asking(
            KapyWebSearch.ask,
            act: (target: 0, markdownNote: true, actions: const []),
          ),
        ),
        throwsA(
          isA<AnswerSearchAsk>().having((ask) => ask.change, 'change', isTrue),
        ),
      );
      expect(cloud.credits, isNull);
      expect(cloud.web, isNull);
    });

    test('a mark that is not a short string is left out, so Search sends '
        'the words without it', () async {
      for (final mark in <Object?>[
        {'mark': 9},
        7,
        '',
        'x' * (KapyWeb.agreedChars + 1),
      ]) {
        final cloud = client(
          (_) => http.Response(
            jsonEncode({
              'ask': {
                'words': ['Pena Palace opening hours'],
                'fromNotes': const <String>[],
                'agreed': mark,
              },
            }),
            200,
          ),
        );
        await expectLater(
          cloud.answer(KapyModel.cloud, asking(KapyWebSearch.on)),
          throwsA(
            isA<AnswerSearchAsk>().having((ask) => ask.agreed, 'agreed', null),
          ),
        );
      }
    });

    test('an ask whose words come from the notes names them, and its mark '
        'goes back as it came with the words', () async {
      final log = <http.Request>[];
      var askFirst = true;
      final cloud = client((_) {
        if (!askFirst) {
          return http.Response(
            jsonEncode({'answer': 'Yes', 'usage': usage}),
            200,
          );
        }
        return http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'ask': {
                'words': ['Rua dos Remédios 41 Lisbon'],
                'fromNotes': ['Rua dos Remédios 41'],
                'agreed': 'mark.1234',
              },
            }),
          ),
          200,
        );
      }, log: log);
      await expectLater(
        cloud.answer(KapyModel.cloud, asking(KapyWebSearch.on)),
        throwsA(
          isA<AnswerSearchAsk>()
              .having((ask) => ask.fromNotes, 'fromNotes', [
                'Rua dos Remédios 41',
              ])
              .having((ask) => ask.agreed, 'agreed', 'mark.1234'),
        ),
      );
      askFirst = false;
      await cloud.answer(
        KapyModel.cloud,
        AnswerRequest(
          question: request.question,
          notes: request.notes,
          today: request.today,
          webSearch: KapyWebSearch.on,
          searchFor: const ['Rua dos Remédios 41 Lisbon'],
          searchAgreed: 'mark.1234',
        ),
      );
      final sent = jsonDecode(log.last.body) as Map;
      expect(sent['searchFor'], ['Rua dos Remédios 41 Lisbon']);
      expect(sent['searchAgreed'], 'mark.1234');
      await cloud.answer(
        KapyModel.cloud,
        AnswerRequest(
          question: request.question,
          notes: request.notes,
          today: request.today,
          webSearch: KapyWebSearch.off,
          searchAgreed: 'mark.1234',
        ),
      );
      expect(
        (jsonDecode(log.last.body) as Map).containsKey('searchAgreed'),
        isFalse,
      );
    });

    test('what it searched for and found, only pages it can open, once '
        'each', () async {
      final cloud = client(
        (_) => http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'answer': 'Yes.',
              'credits': 3,
              'usage': usage,
              'searched': {
                'words': [pena],
                'sources': [
                  {
                    'url': 'https://www.parquesdesintra.pt/en/',
                    'title': 'Parques',
                  },
                  {
                    'url': 'https://www.parquesdesintra.pt/en/',
                    'title': 'Again',
                  },
                  {'url': 'http://plain.example/', 'title': 'Plain'},
                  {'url': 'javascript:alert(1)', 'title': 'No'},
                  {'title': 'No address'},
                  {'url': 'https://timeout.com/', 'title': 'T' * 400},
                ],
              },
            }),
          ),
          200,
        ),
      );
      await cloud.answer(KapyModel.cloud, asking(KapyWebSearch.on));
      expect(cloud.credits, 3);
      expect(cloud.web!.status, KapyWebStatus.searched);
      expect(cloud.web!.words, [pena]);
      expect(cloud.web!.sources, [
        (url: 'https://www.parquesdesintra.pt/en/', title: 'Parques'),
        (url: 'https://timeout.com/', title: 'T' * KapyWeb.titleChars),
      ]);
    });

    test('why it did not search: off and credits are said, unavailable is '
        'not', () async {
      var because = 'off';
      final cloud = client(
        (_) => http.Response(
          jsonEncode({
            'answer': 'Yes.',
            'usage': usage,
            'notSearched': {
              'words': [pena],
              'because': because,
            },
          }),
          200,
        ),
      );
      await cloud.answer(KapyModel.cloud, asking(KapyWebSearch.off));
      expect(
        cloud.web,
        const KapyWeb(status: KapyWebStatus.off, words: [pena]),
      );
      because = 'credits';
      await cloud.answer(KapyModel.cloud, asking(KapyWebSearch.on));
      expect(cloud.web!.status, KapyWebStatus.credits);
      because = 'unavailable';
      await cloud.answer(KapyModel.cloud, asking(KapyWebSearch.on));
      expect(cloud.web, isNull);
    });

    test('a change reads its search beside its pages', () async {
      final cloud = client(
        (_) => http.Response(
          jsonEncode({
            'reply': 'Added.',
            'changes': <Object>[],
            'sources': ['https://www.vfsglobal.com/'],
            'credits': 5,
            'usage': usage,
            'searched': {
              'words': ['Schengen visa'],
              'sources': [
                {'url': 'https://www.vfsglobal.com/', 'title': 'VFS'},
              ],
            },
          }),
          200,
        ),
      );
      final text = await cloud.answer(
        KapyModel.cloud,
        asking(
          KapyWebSearch.on,
          act: (target: 0, markdownNote: true, actions: const []),
        ),
      );
      expect((jsonDecode(text) as Map)['sources'], [
        'https://www.vfsglobal.com/',
      ]);
      expect(cloud.web!.sources.single.url, 'https://www.vfsglobal.com/');
    });

    test('an answer before that searched goes with what it searched', () async {
      final log = <http.Request>[];
      final cloud = client(
        (_) =>
            http.Response(jsonEncode({'answer': 'Yes', 'usage': usage}), 200),
        log: log,
      );
      await cloud.answer(
        KapyModel.cloud,
        AnswerRequest(
          question: 'Is that one open on Tuesdays?',
          notes: const [],
          today: request.today,
          webSearch: KapyWebSearch.on,
          history: [
            KapyMessage(
              id: 'q',
              role: KapyRole.user,
              text: 'Is Pena Palace open on Mondays?',
              at: DateTime.utc(2026),
            ),
            KapyMessage(
              id: 'a',
              role: KapyRole.assistant,
              text: 'Yes.',
              at: DateTime.utc(2026),
              web: const KapyWeb(
                status: KapyWebStatus.searched,
                words: [pena],
                sources: [
                  (url: 'https://www.parquesdesintra.pt/', title: 'Parques'),
                ],
              ),
            ),
            KapyMessage(
              id: 'b',
              role: KapyRole.assistant,
              text: 'Maybe.',
              at: DateTime.utc(2026),
              web: const KapyWeb(status: KapyWebStatus.off, words: [pena]),
            ),
          ],
        ),
      );
      expect((jsonDecode(log.single.body) as Map)['history'], [
        {'role': 'user', 'text': 'Is Pena Palace open on Mondays?'},
        {
          'role': 'assistant',
          'text': 'Yes.',
          'searched': {
            'words': [pena],
            'sources': [
              {'url': 'https://www.parquesdesintra.pt/', 'title': 'Parques'},
            ],
          },
        },
        {'role': 'assistant', 'text': 'Maybe.'},
      ]);
    });
  });
}
