import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kapy_notes/ai/kapy_ai_controller.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/ai/talk/kapy_talk.dart';
import 'package:kapy_notes/calc/engine.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/mcp/mcp_library.dart';
import 'package:kapy_notes/sync/key_store.dart';

import '../ai_fakes.dart';
import 'talk_fakes.dart';

const _kyoto = 'Kyoto in April\nBefore we go\n- [ ] Suica card';

void main() {
  late MemoryStore store;
  late NotesStore notes;
  late FakeConnection connection;
  late FakeAudio audio;

  setUp(() async {
    store = MemoryStore();
    notes = await notesWith([
      noteJson('kyoto', _kyoto),
      noteJson('milk', 'Groceries\n- [ ] milk'),
    ], store: store);
    connection = FakeConnection();
    audio = FakeAudio();
  });

  Future<KapyAiController> build() async {
    final ai = KapyAiController(
      store: store,
      notes: notes,
      device: FakeDeviceModel(),
      billing: await billingOn(pro: true),
      token: () => 'session-token',
      client: MockClient((request) async => http.Response('{}', 404)),
      secrets: InMemorySecureStore(),
      apiBaseUrl: Uri.parse('https://api.test/'),
      now: () => testNow,
      environment: const {},
      library: McpLibrary(notes: notes, engine: CalcEngine.new),
      markdownNote: () => true,
      deviceId: () => 'phone-1',
      talkLanguage: () => 'hi',
    );
    addTearDown(ai.dispose);
    return ai;
  }

  Future<KapyTalk> started(KapyAiController ai, {String? noteId}) async {
    final talk = ai.startTalk(
      audio,
      noteId: noteId,
      connect: () async => connection,
    );
    await pumpEventQueue();
    return talk;
  }

  test(
    'a talk in a note reads that note first, with what Kapy can do and the day',
    () async {
      final ai = await build();
      await started(ai, noteId: 'kyoto');
      final start = connection.sent.first;
      expect(start['t'], 'start');
      expect(start['lang'], 'hi');
      final context = start['context']! as Map<String, Object?>;
      final read = context['notes']! as List;
      expect((read.first as Map)['title'], 'Kyoto in April');
      expect(context['target'], 0);
      expect(context['markdownNote'], isTrue);
      expect(
        context['today'],
        '${testNow.year}-${testNow.month.toString().padLeft(2, '0')}-${testNow.day.toString().padLeft(2, '0')}',
      );
      expect([
        for (final action in context['actions']! as List)
          (action as Map)['name'],
      ], contains('add_task'));
    },
  );

  test('from the bar no note is the open one', () async {
    final ai = await build();
    await started(ai);
    final context = connection.sent.first['context']! as Map<String, Object?>;
    expect(context['target'], isNull);
    expect((context['notes']! as List), hasLength(2));
  });

  test(
    'an answer is made as a typed one is, and the talk is kept as one chat',
    () async {
      final ai = await build();
      final talk = await started(ai);
      connection.say({
        't': 'final',
        'turn': 1,
        'text': 'Add buy a rail pass to my Kyoto note.',
      });
      connection.say({
        't': 'done',
        'turn': 1,
        'reply': 'Done, I added it.',
        'changes': [],
        'newNote': null,
        'actions': [
          {
            'do': 'add_task',
            'input':
                '{"note":"Kyoto in April","text":"Buy a rail pass","when":null}',
          },
        ],
        'cut': false,
      });
      await pumpEventQueue();
      expect(
        notes.allNotes.firstWhere((note) => note.id == 'kyoto').body,
        contains('Buy a rail pass'),
      );
      final chat = ai.chats.firstWhere((chat) => chat.talk != null);
      expect(chat.messages.map((message) => (message.role, message.text)), [
        (KapyRole.user, 'Add buy a rail pass to my Kyoto note.'),
        (KapyRole.assistant, 'Done, I added it.'),
      ]);
      expect(chat.messages.last.act?.status, KapyActStatus.applied);
      expect(chat.messages.last.credits, 0);
      expect(talk.lines.last.answerId, chat.messages.last.id);

      connection.say({'t': 'final', 'turn': 2, 'text': 'Thanks.'});
      connection.say({
        't': 'done',
        'turn': 2,
        'reply': 'Any time.',
        'changes': [],
        'newNote': null,
        'actions': [],
        'cut': false,
      });
      await pumpEventQueue();
      expect(ai.chats.where((chat) => chat.talk != null), hasLength(1));
      expect(
        ai.chats.firstWhere((chat) => chat.talk != null).messages,
        hasLength(4),
      );
    },
  );

  test(
    'a cut-in answer is kept as far as it was heard, and makes nothing',
    () async {
      final ai = await build();
      await started(ai);
      connection.say({
        't': 'final',
        'turn': 1,
        'text': 'Walk me through my Kyoto note.',
      });
      connection.say({
        't': 'done',
        'turn': 1,
        'reply': 'You fly out on',
        'changes': [],
        'newNote': null,
        'actions': [
          {
            'do': 'add_task',
            'input':
                '{"note":"Kyoto in April","text":"Buy a rail pass","when":null}',
          },
        ],
        'cut': true,
      });
      connection.say({'t': 'final', 'turn': 2, 'text': 'Only the bookings.'});
      connection.say({
        't': 'done',
        'turn': 2,
        'reply': '',
        'changes': [],
        'newNote': null,
        'actions': [],
        'cut': true,
      });
      await pumpEventQueue();
      expect(
        notes.allNotes.firstWhere((note) => note.id == 'kyoto').body,
        isNot(contains('Buy a rail pass')),
      );
      final chat = ai.chats.firstWhere((chat) => chat.talk != null);
      expect(chat.messages.map((message) => (message.role, message.text)), [
        (KapyRole.user, 'Walk me through my Kyoto note.'),
        (KapyRole.assistant, 'You fly out on…'),
      ]);
      expect(chat.messages.last.act, isNull);
    },
  );

  test(
    'an answer cut in on once whole keeps what was heard, its change kept',
    () async {
      final ai = await build();
      await started(ai);
      connection.say({
        't': 'final',
        'turn': 1,
        'text': 'Add buy a rail pass to my Kyoto note.',
      });
      connection.say({
        't': 'done',
        'turn': 1,
        'reply': 'Done, I added it. Anything else for Kyoto?',
        'changes': [],
        'newNote': null,
        'actions': [
          {
            'do': 'add_task',
            'input':
                '{"note":"Kyoto in April","text":"Buy a rail pass","when":null}',
          },
        ],
        'cut': false,
      });
      await pumpEventQueue();
      connection.say({'t': 'stop', 'turn': 1});
      connection.say({
        't': 'done',
        'turn': 1,
        'reply': 'Done, I added it.',
        'changes': [],
        'newNote': null,
        'actions': [],
        'cut': true,
      });
      await pumpEventQueue();
      final chat = ai.chats.firstWhere((chat) => chat.talk != null);
      expect(chat.messages.map((message) => (message.role, message.text)), [
        (KapyRole.user, 'Add buy a rail pass to my Kyoto note.'),
        (KapyRole.assistant, 'Done, I added it…'),
      ]);
      expect(chat.messages.last.act?.status, KapyActStatus.applied);
      expect(
        'Buy a rail pass'.allMatches(
          notes.allNotes.firstWhere((note) => note.id == 'kyoto').body,
        ),
        hasLength(1),
      );
    },
  );

  test('closing the talk ends it and puts it away', () async {
    final ai = await build();
    final talk = await started(ai);
    ai.closeTalk();
    expect(ai.talk, isNull);
    expect(talk.stopped, TalkStop.ended);
    expect(connection.sent.last, {'t': 'end'});
  });
}
