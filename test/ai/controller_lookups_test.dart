import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/ai/kapy_ai_controller.dart';
import 'package:kapy_notes/ai/media_native.dart';
import 'package:kapy_notes/ai/note_media.dart';
import 'package:kapy_notes/calc/engine.dart';
import 'package:kapy_notes/data/blob_store.dart';
import 'package:kapy_notes/data/layout_prefs.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/data/note_attachment.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/mcp/mcp_library.dart';
import 'package:kapy_notes/mcp/mcp_settings.dart';
import 'package:kapy_notes/sync/key_store.dart';

import 'ai_fakes.dart';

/// Kapy AI Cloud looking things up on the device (KAP-1050), through the
/// controller: what each request carries, what the person sees, and what
/// it keeps.
void main() {
  late MemoryStore store;
  late NotesStore notes;
  late List<Map<String, Object?>> sent;
  late List<String> replies;
  late bool lookupsOn;

  setUp(() async {
    store = MemoryStore();
    notes = await notesWith([
      noteJson('lease', 'Rent agreement\nThe lease runs to 31 August 2027.'),
      noteJson('kyoto', 'Kyoto in April\nSuica card\n☐ Book the ryokan'),
      noteJson(
        'march',
        'Lisbon\nTram 28',
        updated: testNow.subtract(const Duration(days: 3)),
      ),
      noteJson('diary', 'Secret diary\nThe lease is a secret', hidden: true),
    ], store: store);
    sent = [];
    replies = [];
    lookupsOn = true;
  });

  Map<String, Object?> usage() => {
    'used': 3,
    'limit': 500,
    'remaining': 497,
    'resetsAt': testNow.add(const Duration(days: 9)).toIso8601String(),
    if (lookupsOn) 'lookups': 1,
  };

  String sse(List<(String, Object)> events) => [
    for (final (name, data) in events)
      'event: $name\ndata: ${jsonEncode(data)}\n\n',
  ].join();

  String answer(String text, {Object? remember}) => sse([
    ('delta', {'text': text}),
    (
      'done',
      {'answer': text, 'credits': 1, 'usage': usage(), 'remember': ?remember},
    ),
  ]);

  String lookup(List<Map<String, Object?>> calls, {String token = 't'}) => sse([
    ('lookup', {'calls': calls, 'roundToken': token}),
  ]);

  Future<KapyAiController> build({NoteMediaReader? media}) async {
    final ai = KapyAiController(
      media: media,
      store: store,
      notes: notes,
      device: FakeDeviceModel(),
      billing: await billingOn(pro: true),
      token: () => 'session-token',
      client: MockClient.streaming((request, bytes) async {
        final raw = utf8.decode(await bytes.expand((b) => b).toList());
        if (request.url.path.endsWith('/ai/usage')) {
          return http.StreamedResponse(
            Stream.value(utf8.encode(jsonEncode(usage()))),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        sent.add((jsonDecode(raw) as Map).cast<String, Object?>());
        final reply = replies.isEmpty
            ? answer('cloud answer')
            : replies.removeAt(0);
        return http.StreamedResponse(
          Stream.value(utf8.encode(reply)),
          200,
          headers: {'content-type': 'text/event-stream; charset=utf-8'},
        );
      }),
      secrets: InMemorySecureStore(),
      apiBaseUrl: Uri.parse('https://api.test/'),
      now: () => testNow,
      environment: const {},
      library: McpLibrary(
        notes: notes,
        engine: CalcEngine.new,
        settings: McpSettings(prefs: LayoutPrefs(store)),
      ),
    );
    addTearDown(ai.dispose);
    await pumpEventQueue();
    return ai;
  }

  Future<void> ask(KapyAiController ai, String question) async {
    await ai.ask(question);
    if (ai.pending is KapyCloudConsent) await ai.proceed();
  }

  List<String> titles(Map<String, Object?> body) => [
    for (final note in body['notes']! as List) (note as Map)['title'] as String,
  ];

  test(
    'a question offers the lookups with the library and refs, runs a '
    'round on the device, says what it is doing, and lists what it read',
    () async {
      final ai = await build();
      replies = [
        lookup([
          {'id': 'r1c1', 'name': 'find_notes', 'arguments': '{"words":"rent"}'},
        ]),
        lookup([
          {'id': 'r2c1', 'name': 'read_notes', 'arguments': '{"refs":["n1"]}'},
        ], token: 't2'),
        answer('It runs to 31 August 2027.'),
      ];
      final seen = <String>[];
      ai.addListener(() {
        if (ai.looking case final line? when seen.lastOrNull != line) {
          seen.add(line);
        }
      });
      await ask(ai, 'Show me the rent agreement');
      expect(seen, ['Looking for “rent”', 'Reading “Rent agreement”']);
      expect(ai.looking, isNull);
      final [first, second, third] = sent;
      expect(first['lookups'], 1);
      expect((first['library']! as Map)['notes'], 3);
      expect(second['roundToken'], 't');
      expect(third['roundToken'], 't2');
      expect((third['rounds']! as List), hasLength(2));
      expect(jsonEncode(third), isNot(contains('Secret diary')));
      final answered = ai.current!.messages.last;
      expect(answered.text, 'It runs to 31 August 2027.');
      expect(answered.read.map((ref) => ref.noteId), contains('lease'));
      expect(answered.looked, isTrue);
      expect(
        answered.matching,
        answered.read.length,
        reason: 'an older app then says "Read the 2 matching notes"',
      );
    },
  );

  test('an answer that read no note through the lookups lists its notes as '
      'before', () async {
    final ai = await build();
    replies = [
      lookup([
        {
          'id': 'r1c1',
          'name': 'calculate',
          'arguments': '{"expression":"2+2"}',
        },
      ]),
      answer('4.'),
    ];
    await ask(ai, 'Show me the rent agreement');
    expect(ai.current!.messages.last.looked, isFalse);
  });

  test('once the server says it looks things up, a question nothing matches '
      'leaves the latest notes for the model to ask for, and keeps the short '
      'summary', () async {
    final ai = await build();
    await ask(ai, 'zebra quokka?');
    expect(
      titles(sent.last),
      contains('Lisbon'),
      reason: 'until the server has said, the latest notes go',
    );
    await ask(ai, 'zebra quokka?');
    final body = sent.last;
    expect(body['lookups'], 1);
    expect(titles(body), isNot(contains('Lisbon')));
    expect(titles(body), contains('Your Kapy Notes'));
  });

  testWidgets('a question with a picture is never offered the lookups, so '
      'the latest notes go with it after all', (tester) async {
    await tester.runAsync(() async {
      final temp = await Directory.systemTemp.createTemp('kapy-lookups-');
      addTearDown(() => temp.delete(recursive: true));
      final blobs = BlobStore(directory: Directory('${temp.path}/blobs'));
      final picture = NoteImageRef(
        offset: 11,
        hash: await blobs.put(
          img.encodePng(img.Image(width: 64, height: 32)),
          extension: 'png',
        ),
        key: Uint8List(32),
        mime: 'image/png',
        width: 64,
        height: 32,
        bytes: 1,
      );
      store = MemoryStore();
      notes = await notesWith([
        noteJson('lease', 'Rent agreement\nThe lease runs to 31 August 2027.'),
        noteJson(
          'march',
          'Lisbon\nTram 28',
          updated: testNow.subtract(const Duration(days: 3)),
        ),
        Note(
          id: 'board',
          body: 'Whiteboard\n${NoteAttachmentRef.placeholder}',
          attachments: [picture],
          createdAt: testNow,
          updatedAt: testNow,
        ).toJson(),
      ], store: store);
      final ai = await build(
        media: NoteMediaReader(
          blobs: blobs,
          native: const PlatformMediaNative(),
          cache: () async => Directory('${temp.path}/cache'),
        ),
      );
      await ask(ai, 'zebra quokka?');
      await ask(ai, 'zebra quokka?');
      expect(sent.last['lookups'], 1, reason: 'the server has said it looks');
      expect(titles(sent.last), isNot(contains('Lisbon')));

      await ask(ai, 'What does the whiteboard say about zebra quokka mango?');
      final body = sent.last;
      expect(body['images'], hasLength(1));
      expect(body.containsKey('lookups'), isFalse);
      expect(body.containsKey('library'), isFalse);
      expect(titles(body), containsAll(['Whiteboard', 'Lisbon']));
    });
  });

  test('while the server doesn\'t look things up, the latest notes go as '
      'before', () async {
    lookupsOn = false;
    final ai = await build();
    await ask(ai, 'zebra quokka?');
    expect(titles(sent.last), contains('Lisbon'));
    expect(titles(sent.last), contains('Your Kapy Notes'));
  });

  test('a lasting thing the person says is kept with its line and Undo, the '
      'first time with where to see them all; and only their own words are '
      'checked', () async {
    final ai = await build();
    replies = [
      answer('Rajma.', remember: {'fact': 'You are vegetarian.'}),
    ];
    await ask(ai, 'Mujhe paneer pasand hai. Which recipes can I make?');
    expect(sent.last['rememberCheck'], 1);
    final question = ai.current!.messages.firstWhere(
      (message) => message.role == KapyRole.user,
    );
    final note = ai.memoryNote(question.id)!;
    expect(note.remembered, ['You are vegetarian']);
    expect(note.hint, KapyMemoryNote.firstNoticedHint);
    expect(ai.memories.all.map((memory) => memory.text.v), [
      'You are vegetarian',
    ]);

    replies = [
      answer('Sure.', remember: {'fact': 'You live in Pune.'}),
    ];
    await ask(ai, 'Main Pune mein rehta hoon. Any cafe notes?');
    final next = ai.current!.messages.lastWhere(
      (message) => message.role == KapyRole.user,
    );
    expect(ai.memoryNote(next.id)!.hint, isNull);

    ai.undoMemory(next.id);
    expect(ai.memories.all.map((memory) => memory.text.v), [
      'You are vegetarian',
    ]);

    await ask(ai, 'When does my lease end?');
    expect(sent.last.containsKey('rememberCheck'), isFalse);
  });

  test('nothing out of bounds is kept, whatever the server says, and Memory '
      'off asks nothing', () async {
    final ai = await build();
    replies = [
      answer('OK.', remember: {'fact': 'You are diabetic.'}),
    ];
    await ask(ai, 'I need low sugar recipes, what do I have?');
    expect(ai.memories.all, isEmpty);

    ai.memories.on = false;
    await ask(ai, "I'm vegetarian, which recipes can I make?");
    expect(sent.last.containsKey('rememberCheck'), isFalse);
  });

  test('earlier chats that read a note Kapy AI may not read now are never '
      'searched', () async {
    final ai = await build();
    replies = [answer('About the lease.')];
    await ask(ai, 'What about the lease?');
    ai.newChat();
    replies = [
      lookup([
        {'id': 'r1c1', 'name': 'find_chats', 'arguments': '{"words":"lease"}'},
      ]),
      answer('You asked about it before.'),
    ];
    await ask(ai, 'Did we talk about the lease?');
    final found = ((sent.last['rounds']! as List).single as Map)['results'];
    expect(jsonEncode(found), contains('About the lease.'));

    notes.hide('lease');
    replies = [
      lookup([
        {'id': 'r1c1', 'name': 'find_chats', 'arguments': '{"words":"lease"}'},
      ]),
      answer('Nothing.'),
    ];
    ai.newChat();
    await ask(ai, 'Did we talk about the lease?');
    final hidden = ((sent.last['rounds']! as List).single as Map)['results'];
    expect(jsonEncode(hidden), isNot(contains('About the lease.')));
  });
}
