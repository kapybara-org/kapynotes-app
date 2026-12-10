import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kapy_notes/ai/answer_engine.dart';
import 'package:kapy_notes/ai/cloud_client.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/ai/retrieval.dart';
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
      act: (target: 0, markdownNote: true, research: true, actions: const []),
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
        expect(sent['research'], isTrue);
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

    test('too few credits to look things up is its own failure, with the '
        'usage', () async {
      final cloud = client(
        (_) => http.Response(
          jsonEncode({'error': 'research needs credits', 'usage': usage}),
          429,
        ),
      );
      await expectLater(
        cloud.answer(KapyModel.cloud, acting),
        throwsA(isA<AnswerResearchUnavailable>()),
      );
      expect(cloud.usage, isNotNull);
    });

    test(
      'looking things up turned off on the server is the same failure',
      () async {
        final cloud = client(
          (_) => http.Response(jsonEncode({'error': 'research off'}), 503),
        );
        await expectLater(
          cloud.answer(KapyModel.cloud, acting),
          throwsA(isA<AnswerResearchUnavailable>()),
        );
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
}
