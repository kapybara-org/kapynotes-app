import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kapy_notes/ai/answer_engine.dart';
import 'package:kapy_notes/ai/cloud_client.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/ai/local_tools.dart';
import 'package:kapy_notes/ai/open_router.dart';
import 'package:kapy_notes/ai/retrieval.dart';
import 'package:kapy_notes/ai/server_events.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/speech/apple_summarizer.dart';
import 'package:kapy_notes/sync/key_store.dart';

import 'ai_fakes.dart';
import 'fake_cli.dart';

/// [text] as bytes cut into pieces of [size], so words, lines and
/// characters that take more than one byte all fall across two pieces.
List<List<int>> cut(String text, int size) {
  final bytes = utf8.encode(text);
  return [
    for (var i = 0; i < bytes.length; i += size)
      bytes.sublist(i, i + size > bytes.length ? bytes.length : i + size),
  ];
}

final request = AnswerRequest(
  question: 'Lisbon?',
  notes: [
    ReadNote(
      id: 'a',
      title: 'Trip',
      text: 'Lisbon flights',
      edited: DateTime.utc(2026, 11, 2),
    ),
  ],
  today: DateTime(2026, 11, 17),
);

const answer = 'Flights are **€620** — Lisbon 🇵🇹, then Porto.';

String sse(List<(String, Object)> events) => [
  ': ping\n\n',
  for (final (name, data) in events)
    'event: $name\ndata: ${jsonEncode(data)}\n\n',
].join();

final usage = {
  'used': 11,
  'limit': 500,
  'remaining': 489,
  'resetsAt': DateTime.utc(2026, 12).toIso8601String(),
};

/// Everything [pieces] says, and how it ended: null when it ended well.
Future<(List<String>, Object?)> drain(Stream<String> pieces) async {
  final said = <String>[];
  try {
    await pieces.forEach(said.add);
  } catch (error) {
    return (said, error);
  }
  return (said, null);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('serverEvents', () {
    test('joins lines and characters split across chunks', () async {
      const text =
          'event: delta\ndata: {"text":"€ and 🧾"}\n\n'
          ': ping\n\ndata: one\ndata: two\n\n';
      for (final size in [1, 2, 3, 5, 7]) {
        final events = await serverEvents(
          Stream.fromIterable(cut(text, size)),
        ).toList();
        expect(events, [
          (event: 'delta', data: '{"text":"€ and 🧾"}'),
          (event: 'message', data: 'one\ntwo'),
        ], reason: 'size $size');
      }
    });
  });

  group('Kapy AI Cloud', () {
    KapyCloudClient cloud(
      Future<http.StreamedResponse> Function(http.BaseRequest) answer, {
      List<http.BaseRequest>? log,
    }) => KapyCloudClient(
      baseUrl: Uri.parse('https://api.test/'),
      token: () => 'tok',
      client: MockClient.streaming((request, _) {
        log?.add(request);
        return answer(request);
      }),
    );

    http.StreamedResponse streamed(List<List<int>> chunks) =>
        http.StreamedResponse(
          Stream.fromIterable(chunks),
          200,
          headers: {'content-type': 'text/event-stream; charset=utf-8'},
        );

    test(
      'reads pieces cut mid-word and mid-character, then the usage',
      () async {
        final body = sse([
          ('delta', {'text': answer.substring(0, 13)}),
          ('delta', {'text': answer.substring(13)}),
          ('done', {'answer': answer, 'credits': 1, 'usage': usage}),
        ]);
        for (final size in [1, 3, 64]) {
          final log = <http.BaseRequest>[];
          final client = cloud(
            (_) async => streamed(cut(body, size)),
            log: log,
          );
          final pieces = await client.stream(KapyModel.cloud, request).toList();
          expect(pieces.join(), answer, reason: 'size $size');
          expect(client.usage?.remaining, 489);
          expect(client.credits, 1);
          expect(log.single.headers['accept'], 'text/event-stream');
        }
      },
    );

    test('a server from before streaming answers whole', () async {
      final client = cloud(
        (_) async => http.StreamedResponse(
          Stream.value(
            utf8.encode(jsonEncode({'answer': ' Yes. ', 'usage': usage})),
          ),
          200,
          headers: {'content-type': 'application/json'},
        ),
      );
      expect(await client.stream(KapyModel.cloud, request).toList(), ['Yes.']);
      expect(client.usage?.remaining, 489);
    });

    test('a refusal before any words is what it always was', () async {
      final client = cloud(
        (_) async => http.StreamedResponse(
          Stream.value(
            utf8.encode(jsonEncode({'error': 'limit reached', 'usage': usage})),
          ),
          429,
        ),
      );
      await expectLater(
        client.stream(KapyModel.cloud, request).toList(),
        throwsA(isA<AnswerLimitReached>()),
      );
    });

    test('an error after some words keeps them and fails', () async {
      final client = cloud(
        (_) async => streamed(
          cut(
            sse([
              ('delta', {'text': 'Flights are'}),
              ('error', {'error': 'model failed'}),
            ]),
            4,
          ),
        ),
      );
      final (pieces, failure) = await drain(
        client.stream(KapyModel.cloud, request),
      );
      expect(pieces.join(), 'Flights are');
      expect(failure, isA<AnswerFailed>());
    });

    test(
      'each search is told as it starts, and done says what it found',
      () async {
        final client = cloud(
          (_) async => streamed(
            cut(
              sse([
                (
                  'search',
                  {
                    'words': ['Pena Palace opening hours'],
                  },
                ),
                (
                  'search',
                  {
                    'words': ['Pena Palace tickets', 'Sintra bus'],
                  },
                ),
                ('delta', {'text': 'Yes.'}),
                (
                  'done',
                  {
                    'answer': 'Yes.',
                    'credits': 3,
                    'usage': usage,
                    'searched': {
                      'words': ['Pena Palace opening hours'],
                      'sources': [
                        {
                          'url': 'https://www.parquesdesintra.pt/',
                          'title': 'P',
                        },
                      ],
                    },
                  },
                ),
              ]),
              5,
            ),
          ),
        );
        final searches = <List<String>>[];
        client.onSearch = searches.add;
        final (pieces, failure) = await drain(
          client.stream(KapyModel.cloud, request),
        );
        expect(failure, isNull);
        expect(pieces.join(), 'Yes.');
        expect(searches, [
          ['Pena Palace opening hours'],
          ['Pena Palace tickets', 'Sintra bus'],
        ]);
        expect(client.credits, 3);
        expect(
          client.web!.sources.single.url,
          'https://www.parquesdesintra.pt/',
        );
      },
    );

    test(
      'the notice ends the stream with its words, whatever came before',
      () async {
        final client = cloud(
          (_) async => streamed(
            cut(
              sse([
                ('delta', {'text': 'Let me check'}),
                (
                  'ask',
                  {
                    'ask': {
                      'words': ['Pena Palace opening hours'],
                    },
                  },
                ),
              ]),
              6,
            ),
          ),
        );
        final (_, failure) = await drain(
          client.stream(KapyModel.cloud, request),
        );
        expect(
          failure,
          isA<AnswerSearchAsk>().having((ask) => ask.words, 'words', [
            'Pena Palace opening hours',
          ]),
        );
        expect(client.credits, isNull);
      },
    );

    test('a connection that ends before done is a dropped one', () async {
      final client = cloud(
        (_) async => streamed(
          cut(
            sse([
              ('delta', {'text': 'Fli'}),
            ]),
            8,
          ),
        ),
      );
      final (pieces, failure) = await drain(
        client.stream(KapyModel.cloud, request),
      );
      expect(pieces, ['Fli']);
      expect((failure! as AnswerFailed).message, KapyCloudClient.dropped);
    });

    test('Stop aborts the request and fails nothing', () async {
      final body = StreamController<List<int>>();
      final log = <http.BaseRequest>[];
      final client = cloud(
        (_) async => http.StreamedResponse(
          body.stream,
          200,
          headers: {'content-type': 'text/event-stream'},
        ),
        log: log,
      );
      final pieces = <String>[];
      Object? failure;
      final listening = client
          .stream(KapyModel.cloud, request)
          .listen(pieces.add, onError: (Object e) => failure = e);
      body.add(
        utf8.encode(
          sse([
            ('delta', {'text': 'Fli'}),
          ]),
        ),
      );
      await settle();
      expect(pieces, ['Fli']);
      await listening.cancel();
      final sent = log.single as http.Abortable;
      var aborted = false;
      unawaited(sent.abortTrigger!.then((_) => aborted = true));
      await settle();
      expect(aborted, isTrue);
      body.add(
        utf8.encode(
          sse([
            ('delta', {'text': 'ghts'}),
          ]),
        ),
      );
      await body.close();
      await settle();
      expect(pieces, ['Fli']);
      expect(failure, isNull);
    });
  });

  group('your own key', () {
    late InMemorySecureStore secrets;
    setUp(() async {
      secrets = InMemorySecureStore();
      await secrets.write(OpenRouterAccount.keyEntry, 'sk-or-test');
    });

    Future<OpenRouterAccount> account(
      Future<http.StreamedResponse> Function(http.BaseRequest) answer, {
      List<http.BaseRequest>? log,
    }) async {
      final account = OpenRouterAccount(
        secrets: secrets,
        client: MockClient.streaming((request, _) {
          log?.add(request);
          return answer(request);
        }),
      );
      await account.load();
      return account;
    }

    String chunks(List<String> texts) => [
      for (final text in texts)
        'data: ${jsonEncode({
          'choices': [
            {
              'delta': {'content': text},
            },
          ],
        })}\n\n',
      ': OPENROUTER PROCESSING\n\n',
      'data: [DONE]\n\n',
    ].join();

    const model = KapyModel(
      kind: KapyModelKind.openRouter,
      id: 'google/gemini-3.8-flash',
      label: 'Fast',
    );

    test('asks for a stream and reads it, cut anywhere', () async {
      for (final size in [1, 5, 100]) {
        final log = <http.BaseRequest>[];
        final own = await account(
          (_) async => http.StreamedResponse(
            Stream.fromIterable(
              cut(
                chunks([answer.substring(0, 20), answer.substring(20)]),
                size,
              ),
            ),
            200,
            headers: {'content-type': 'text/event-stream'},
          ),
          log: log,
        );
        expect(
          (await own.stream(model, request).toList()).join(),
          answer,
          reason: 'size $size',
        );
        final body = jsonDecode((log.single as http.Request).body) as Map;
        expect(body['stream'], isTrue);
      }
    });

    test('an error inside the stream fails it', () async {
      final own = await account(
        (_) async => http.StreamedResponse(
          Stream.value(
            utf8.encode(
              '${chunks(['Fli']).split('data: [DONE]').first}'
              'data: {"error":{"message":"x"}}\n\n',
            ),
          ),
          200,
          headers: {'content-type': 'text/event-stream'},
        ),
      );
      await expectLater(
        own.stream(model, request).toList(),
        throwsA(isA<AnswerFailed>()),
      );
    });

    test('a refused key is the account, before any words', () async {
      final own = await account(
        (_) async => http.StreamedResponse(const Stream.empty(), 401),
      );
      await expectLater(
        own.stream(model, request).toList(),
        throwsA(isA<AnswerAccountRejected>()),
      );
    });
  });

  group('Claude Code', () {
    String line(Map<String, Object?> event) => '${jsonEncode(event)}\n';
    String delta(String text) => line({
      'type': 'stream_event',
      'event': {
        'type': 'content_block_delta',
        'index': 0,
        'delta': {'type': 'text_delta', 'text': text},
      },
    });
    final output = [
      line({'type': 'system', 'subtype': 'init'}),
      delta(answer.substring(0, 9)),
      delta(answer.substring(9)),
      line({'type': 'assistant', 'message': {}}),
      line({'type': 'result', 'is_error': false, 'result': answer}),
    ].join();

    test('reads each piece as it is written, cut anywhere', () async {
      for (final size in [1, 2, 7, 4096]) {
        final pieces = <String>[];
        final result = await ClaudeCodeCli.streamed(
          Stream.fromIterable(cut(output, size)),
          pieces.add,
        );
        expect(pieces.join(), answer, reason: 'size $size');
        expect(result, answer);
      }
    });

    test('a result that says it failed is no answer', () async {
      final result = await ClaudeCodeCli.streamed(
        Stream.value(
          utf8.encode(
            delta('Hal') +
                line({'type': 'result', 'is_error': true, 'result': 'x'}),
          ),
        ),
        (_) {},
      );
      expect(result, isNull);
    });

    test('the program is asked for its stream, and Stop ends it', () async {
      final cli = await FakeCli.create(
        version: '2.1.229 (Claude Code)',
        reply: delta('Flights'),
        afterReply: 'sleep 30',
      );
      addTearDown(cli.dispose);
      final claude = ClaudeCodeCli(executable: cli.path);
      const model = KapyModel(
        kind: KapyModelKind.claudeCode,
        id: 'sonnet',
        label: 'Claude Code',
      );
      final pieces = <String>[];
      final started = DateTime.now();
      final listening = claude.stream(model, request).listen(pieces.add);
      for (var i = 0; i < 200 && pieces.isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(pieces, ['Flights']);
      await listening.cancel();
      final run = cli.answers().single;
      expect(run.argv, containsAllInOrder(['--output-format', 'stream-json']));
      expect(run.argv, contains('--include-partial-messages'));
      expect(run.argv, contains('--verbose'));
      expect(DateTime.now().difference(started).inSeconds, lessThan(20));
    });
  });

  group('Apple Intelligence', () {
    const channel = MethodChannel(AppleSummarizer.channelName);
    const answers = EventChannel('${AppleSummarizer.channelName}/answer');
    late TestDefaultBinaryMessenger messenger;
    setUp(() {
      AppPlatform.debugTargetPlatformOverride = TargetPlatform.macOS;
      messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        channel,
        (call) async => call.method == 'availability' ? 'ready' : null,
      );
    });
    tearDown(() {
      AppPlatform.debugTargetPlatformOverride = null;
      messenger.setMockMethodCallHandler(channel, null);
      messenger.setMockStreamHandler(answers, null);
    });

    test('passes on what is new in each snapshot', () async {
      messenger.setMockStreamHandler(
        answers,
        MockStreamHandler.inline(
          onListen: (_, events) {
            events
              ..success('Fli')
              ..success('Flights a')
              ..success('Flights are €620.')
              ..endOfStream();
          },
        ),
      );
      final pieces = await AppleSummarizer()
          .answerStream(instructions: 'i', prompt: 'p')
          .toList();
      expect(pieces, ['Fli', 'ghts a', 're €620.']);
    });

    test('Stop cancels the model', () async {
      var cancelled = false;
      messenger.setMockStreamHandler(
        answers,
        MockStreamHandler.inline(
          onListen: (_, events) => events.success('Fli'),
          onCancel: (_) => cancelled = true,
        ),
      );
      final pieces = <String>[];
      final listening = AppleSummarizer()
          .answerStream(instructions: 'i', prompt: 'p')
          .listen(pieces.add);
      await settle();
      expect(pieces, ['Fli']);
      await listening.cancel();
      await settle();
      expect(cancelled, isTrue);
    });

    test('a failure partway fails the stream', () async {
      messenger.setMockStreamHandler(
        answers,
        MockStreamHandler.inline(
          onListen: (_, events) => events
            ..success('Fli')
            ..error(code: 'failed'),
        ),
      );
      final (pieces, failure) = await drain(
        AppleSummarizer().answerStream(instructions: 'i', prompt: 'p'),
      );
      expect(pieces, ['Fli']);
      expect(failure, isNotNull);
    });
  });
}
