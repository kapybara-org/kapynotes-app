import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kapy_notes/ai/answer_engine.dart';
import 'package:kapy_notes/ai/answer_handles.dart';
import 'package:kapy_notes/ai/cloud_client.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/ai/lookups.dart';
import 'package:kapy_notes/ai/retrieval.dart';
import 'package:kapy_notes/calc/engine.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/mcp/mcp_library.dart';

import 'ai_fakes.dart';

final usage = {
  'used': 11,
  'limit': 500,
  'remaining': 489,
  'resetsAt': DateTime.utc(2026, 12).toIso8601String(),
};

String sse(List<(String, Object)> events) => [
  for (final (name, data) in events)
    'event: $name\ndata: ${jsonEncode(data)}\n\n',
].join();

http.StreamedResponse streamed(String body) => http.StreamedResponse(
  Stream.value(utf8.encode(body)),
  200,
  headers: {'content-type': 'text/event-stream; charset=utf-8'},
);

void main() {
  late NotesStore notes;
  late McpLibrary library;
  late String lease;
  late String lisbon;

  setUp(() async {
    notes = NotesStore(MemoryStore(), now: () => DateTime(2026, 11, 28));
    await notes.load();
    lisbon = notes
        .create(body: 'Lisbon trip\nflights = 420', authored: false)
        .id;
    lease = notes
        .create(
          body: 'Rent agreement\nThe lease runs to 31 August 2027.',
          authored: false,
        )
        .id;
    library = McpLibrary(notes: notes, engine: () => CalcEngine());
  });

  KapyLookups lookups() => KapyLookups(
    library: library,
    chats: () => const [],
    now: () => DateTime(2026, 11, 30),
    engine: () => CalcEngine(),
  );

  AnswerRequest asking({
    KapyLookups? lookups,
    bool rememberCheck = false,
    AnswerHandles? handles,
  }) => AnswerRequest(
    question: 'When does my lease end?',
    notes: [
      ReadNote(
        id: lisbon,
        title: 'Lisbon trip',
        text: 'flights = 420',
        edited: DateTime.utc(2026, 11, 2),
      ),
    ],
    memories: const ['I live in Pune'],
    today: DateTime(2026, 11, 30),
    lookups: lookups,
    rememberCheck: rememberCheck,
    handles: handles,
  );

  KapyCloudClient cloud(
    List<http.StreamedResponse Function(Map<String, Object?> body)> replies,
    List<Map<String, Object?>> sent,
  ) => KapyCloudClient(
    baseUrl: Uri.parse('https://api.test/'),
    token: () => 'tok',
    client: MockClient.streaming((request, bytes) async {
      final body =
          (jsonDecode(utf8.decode(await bytes.expand((b) => b).toList()))
                  as Map)
              .cast<String, Object?>();
      sent.add(body);
      return replies.removeAt(0)(body);
    }),
  );

  final find = {
    'id': 'r1c1',
    'name': 'find_notes',
    'arguments': '{"words":"lease"}',
  };

  test('runs the lookups the server asks for on this device and asks again '
      'with every round and its token, until the answer', () async {
    final sent = <Map<String, Object?>>[];
    final client = cloud([
      (_) => streamed(
        sse([
          (
            'lookup',
            {
              'calls': [find],
              'roundToken': 't1',
            },
          ),
        ]),
      ),
      (_) => streamed(
        sse([
          ('delta', {'text': 'It runs to 31 August 2027.'}),
          (
            'done',
            {
              'answer': 'It runs to 31 August 2027.',
              'credits': 1,
              'usage': {...usage, 'lookups': 1},
            },
          ),
        ]),
      ),
    ], sent);
    final lines = <String>[];
    client.onLookup = lines.add;
    final looking = lookups();
    final said = await client
        .stream(KapyModel.cloud, asking(lookups: looking))
        .join();
    expect(said, 'It runs to 31 August 2027.');
    expect(lines, ['Looking for “lease”']);
    expect(client.usage?.lookups, isTrue);

    final [first, second] = sent;
    expect(first['lookups'], 1);
    expect(first['library'], {
      'today': '2026-11-30',
      'notes': 2,
      'notebooks': <String>[],
      'tags': <String>[],
    });
    final firstNotes = (first['notes']! as List).cast<Map>();
    expect(firstNotes.first['ref'], 'n1');
    expect(firstNotes.last['title'], memoriesTitle);
    expect(firstNotes.last.containsKey('ref'), isFalse);
    expect(first.containsKey('rounds'), isFalse);

    expect(second['library'], first['library']);
    expect(second['notes'], first['notes']);
    expect(second['roundToken'], 't1');
    final [round] = (second['rounds']! as List).cast<Map>();
    expect(round['calls'], [find]);
    final [result] = (round['results']! as List).cast<Map>();
    expect(result['id'], 'r1c1');
    final found = jsonDecode(result['content'] as String) as Map;
    expect((found['notes'] as List).single['ref'], 'n2');
    expect(looking.refOf(lease), 'n2');
  });

  test("a rich answer's refs are the lookups' own, the same in every "
      'round, and its links keep the note they name', () async {
    final sent = <Map<String, Object?>>[];
    final client = cloud([
      (_) => streamed(
        sse([
          (
            'lookup',
            {
              'calls': [find],
              'roundToken': 't1',
            },
          ),
        ]),
      ),
      (_) => streamed(
        sse([
          ('delta', {'text': 'See [the lease](kapy:n2).'}),
          ('done', {'answer': 'x', 'credits': 1, 'usage': usage}),
        ]),
      ),
    ], sent);
    final looking = lookups();
    final handles = AnswerHandles()..lookups = looking;
    final said = await client
        .stream(KapyModel.cloud, asking(lookups: looking, handles: handles))
        .join();
    final [first, second] = sent;
    expect(first['rich'], 1);
    expect(second['rich'], 1);
    expect((first['notes']! as List).first, containsPair('ref', 'n1'));
    expect(second['notes'], first['notes']);
    expect(handles.kept(said), 'See [the lease](kapy:note/$lease).');
  });

  test('without lookups the request is as before', () async {
    final sent = <Map<String, Object?>>[];
    final client = cloud([
      (_) => streamed(
        sse([
          ('delta', {'text': 'Yes.'}),
          ('done', {'answer': 'Yes.', 'credits': 1, 'usage': usage}),
        ]),
      ),
    ], sent);
    await client.stream(KapyModel.cloud, asking()).join();
    final body = sent.single;
    for (final key in [
      'lookups',
      'library',
      'rounds',
      'roundToken',
      'rememberCheck',
    ]) {
      expect(body.containsKey(key), isFalse, reason: key);
    }
    expect((body['notes']! as List).first.containsKey('ref'), isFalse);
    expect(client.usage?.lookups, isFalse);
  });

  test('a round the server no longer takes fails as a failed answer', () async {
    final client = cloud([
      (_) => streamed(
        sse([
          (
            'lookup',
            {
              'calls': [find],
              'roundToken': 't1',
            },
          ),
        ]),
      ),
      (_) => http.StreamedResponse(
        Stream.value(utf8.encode('{"error":"round expired"}')),
        409,
        headers: {'content-type': 'application/json'},
      ),
    ], []);
    await expectLater(
      client.stream(KapyModel.cloud, asking(lookups: lookups())).join(),
      throwsA(
        isA<AnswerFailed>().having(
          (failed) => failed.message,
          'message',
          "Couldn't answer just now. Try again.",
        ),
      ),
    );
  });

  test('lookups it doesn\'t know, lookups it wasn\'t offered and a fifth '
      'round all fail rather than run', () async {
    http.StreamedResponse lookup(Map<String, Object?> call) => streamed(
      sse([
        (
          'lookup',
          {
            'calls': [call],
            'roundToken': 't',
          },
        ),
      ]),
    );
    final unknown = cloud([
      (_) => lookup({'id': 'x', 'name': 'delete_note', 'arguments': '{}'}),
    ], []);
    await expectLater(
      unknown.stream(KapyModel.cloud, asking(lookups: lookups())).join(),
      throwsA(isA<AnswerFailed>()),
    );
    final unoffered = cloud([(_) => lookup(find)], []);
    await expectLater(
      unoffered.stream(KapyModel.cloud, asking()).join(),
      throwsA(isA<AnswerFailed>()),
    );
    final sent = <Map<String, Object?>>[];
    final endless = cloud([
      for (var i = 0; i < 5; i++) (_) => lookup(find),
    ], sent);
    await expectLater(
      endless.stream(KapyModel.cloud, asking(lookups: lookups())).join(),
      throwsA(isA<AnswerFailed>()),
    );
    expect(sent, hasLength(KapyLookups.roundsMax + 1));
  });

  test('asks what to remember each round until a reply says, and keeps what '
      'it found', () async {
    final sent = <Map<String, Object?>>[];
    final client = cloud([
      (_) => streamed(
        sse([
          (
            'lookup',
            {
              'calls': [find],
              'roundToken': 't1',
            },
          ),
        ]),
      ),
      (_) => streamed(
        sse([
          (
            'lookup',
            {
              'calls': [
                {...find, 'id': 'r2c1'},
              ],
              'roundToken': 't2',
              'remember': {'fact': 'You are vegetarian.'},
            },
          ),
        ]),
      ),
      (_) => streamed(
        sse([
          ('delta', {'text': 'Rajma.'}),
          ('done', {'answer': 'Rajma.', 'credits': 1, 'usage': usage}),
        ]),
      ),
    ], sent);
    await client
        .stream(
          KapyModel.cloud,
          asking(lookups: lookups(), rememberCheck: true),
        )
        .join();
    expect([for (final body in sent) body['rememberCheck']], [1, 1, null]);
    expect(client.remembered?.fact, 'You are vegetarian.');

    final nothing = cloud([
      (_) => streamed(
        sse([
          ('delta', {'text': 'Yes.'}),
          (
            'done',
            {
              'answer': 'Yes.',
              'credits': 1,
              'usage': usage,
              'remember': {'fact': null},
            },
          ),
        ]),
      ),
    ], []);
    await nothing.stream(KapyModel.cloud, asking(rememberCheck: true)).join();
    expect(nothing.remembered, isNotNull);
    expect(nothing.remembered?.fact, isNull);
  });
}
