import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kapy_notes/speech/cloud_summarizer.dart';
import 'package:kapy_notes/speech/speech_api.dart';
import 'package:kapy_notes/speech/summarizer.dart';

void main() {
  test('transcription sends the selected cloud model to the server', () async {
    late http.Request sent;
    final api = HttpSpeechApi(
      baseUrl: Uri.parse('https://api.kapynotes.test/'),
      token: () async => 'session-token',
      client: MockClient((request) async {
        sent = request;
        return http.Response(
          jsonEncode({
            'jobId': '11111111-1111-4111-8111-111111111111',
            'lang': 'en',
            'engine': 'openrouter/microsoft/mai-transcribe-2',
            'segments': [
              {'s': 0, 'e': 800, 't': 'hello'},
            ],
            'usage': {
              'usedSeconds': 10,
              'quotaSeconds': 900,
              'resetsAt': '2026-10-01T00:00:00.000Z',
            },
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }),
    );

    final result = await api.transcribe(
      audio: Uint8List.fromList([1, 2, 3]),
      requestId: '22222222-2222-4222-8222-222222222222',
      model: 'microsoft/mai-transcribe-2',
    );

    expect(sent.url.path, '/speech/transcribe');
    expect(sent.headers['x-speech-model'], 'microsoft/mai-transcribe-2');
    expect(sent.headers['content-type'], 'audio/mp4');
    expect(sent.bodyBytes, [1, 2, 3]);
    expect(result.engine, 'openrouter/microsoft/mai-transcribe-2');
  });

  group('a post from a recording (KAP-1079)', () {
    late List<Map<String, Object?>> sent;
    late Map<String, Object?> reply;

    HttpSpeechApi api() => HttpSpeechApi(
      baseUrl: Uri.parse('https://api.kapynotes.test/'),
      token: () async => 'session-token',
      client: MockClient((request) async {
        expect(request.url.path, '/speech/rewrite');
        sent.add(jsonDecode(request.body) as Map<String, Object?>);
        return http.Response(
          jsonEncode(reply),
          200,
          headers: {'content-type': 'application/json'},
        );
      }),
    );

    setUp(() {
      sent = [];
      reply = {'engine': 'cloud', 'text': 'A post.'};
    });

    test('sends its network and no instruction; anything else sends the '
        'instruction alone', () async {
      await api().rewrite(
        jobId: 'job',
        lang: 'en',
        text: 'transcript',
        instruction: 'Write one post for Threads',
        post: 'threads',
      );
      await api().rewrite(
        jobId: 'job',
        lang: 'en',
        text: 'transcript',
        instruction: '  A haiku  ',
      );
      expect(sent.first, {
        'jobId': 'job',
        'lang': 'en',
        'text': 'transcript',
        'post': 'threads',
      });
      expect(sent.last, {
        'jobId': 'job',
        'lang': 'en',
        'text': 'transcript',
        'instruction': 'A haiku',
      });
    });

    test(
      'reads the story it left out, and a question in place of a post',
      () async {
        reply = {
          'engine': 'cloud',
          'text': 'A post.',
          'another': '  the run after work ',
        };
        final post = await api().rewrite(
          jobId: 'job',
          lang: 'en',
          text: 'transcript',
          instruction: '',
          post: 'x',
        );
        expect(post.text, 'A post.');
        expect(post.another, 'the run after work');
        expect(post.question, isFalse);

        reply = {
          'engine': 'cloud',
          'text': 'What were the calls about?',
          'question': 1,
        };
        final thin = await api().rewrite(
          jobId: 'job',
          lang: 'en',
          text: 'transcript',
          instruction: '',
          post: 'x',
        );
        expect(thin.question, isTrue);
        expect(thin.another, isNull);

        for (final odd in [' ', 3, null]) {
          reply = {'engine': 'cloud', 'text': 'A post.', 'another': odd};
          final read = await api().rewrite(
            jobId: 'job',
            lang: 'en',
            text: 'transcript',
            instruction: '',
            post: 'x',
          );
          expect(read.another, isNull, reason: '$odd');
        }
      },
    );

    test('a question is never a post, and only a post can be one', () async {
      reply = {'engine': 'cloud', 'text': 'What did you ship?', 'question': 1};
      final summarizer = CloudSummarizer(api);
      await expectLater(
        summarizer.rewrite(
          text: 'transcript',
          lang: 'en',
          instruction: '',
          jobId: 'job',
          post: 'linkedin',
        ),
        throwsA(
          isA<RewriteQuestion>().having(
            (thin) => thin.question,
            'question',
            'What did you ship?',
          ),
        ),
      );
      expect(
        await summarizer.rewrite(
          text: 'transcript',
          lang: 'en',
          instruction: 'A haiku',
          jobId: 'job',
        ),
        'What did you ship?',
        reason: 'an instruction gets text, whatever it says',
      );
    });
  });
}
