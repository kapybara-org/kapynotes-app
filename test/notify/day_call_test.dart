import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kapy_notes/ai/kapy_ai_controller.dart';
import 'package:kapy_notes/ai/talk/kapy_talk.dart';
import 'package:kapy_notes/ai/talk/talk_protocol.dart';
import 'package:kapy_notes/ai/talk/talk_socket.dart';
import 'package:kapy_notes/calc/engine.dart';
import 'package:kapy_notes/data/check_in_prefs.dart';
import 'package:kapy_notes/data/note.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/data/task_repeat.dart' show dateOnlyOf;
import 'package:kapy_notes/mcp/mcp_library.dart';
import 'package:kapy_notes/notify/day_call.dart';
import 'package:kapy_notes/notify/day_check_in.dart';
import 'package:kapy_notes/notify/reminder.dart';
import 'package:kapy_notes/sync/key_store.dart';
import 'package:kapy_notes/ui/kapy_ai/kapy_ai_talk.dart';

import '../ai/ai_fakes.dart';
import '../ai/talk/talk_fakes.dart';

/// What the person said in a call, in turns: in Hindi and in English, as
/// people switch.
const _said = [
  'आज ऑफ़िस में बहुत काम था।',
  'But the walk home was lovely, really clear out.',
  'मेरी बहन अगले महीने पुणे जा रही है।',
];

const _usage = {
  'usedSeconds': 0,
  'quotaSeconds': 3600,
  'creditSeconds': 0,
  'proSeconds': 3600,
  'period': 'balance',
};

/// What Kapy said back, none of which may reach My day.
const _kapy = [
  'आपका दिन कैसा रहा?',
  'That sounds like a full day. How did the walk feel?',
  'That must feel strange.',
];

void main() {
  late MemoryStore store;
  late NotesStore notes;
  late CheckInPrefs prefs;
  late DayCheckIn checkIn;
  late FakeConnection connection;
  late FakeAudio audio;
  final today = dateOnlyOf(testNow);

  setUp(() async {
    store = MemoryStore();
    notes = await notesWith([
      noteJson('kyoto', 'Kyoto in April\nBefore we go\n- [ ] Suica card'),
    ], store: store);
    prefs = CheckInPrefs(store);
    checkIn = DayCheckIn(
      prefs: prefs,
      notes: notes,
      days: null,
      now: () => testNow,
    );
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

  Future<KapyTalk> dayCall(
    KapyAiController ai, {
    TalkConnector? connect,
  }) async {
    final talk = ai.startTalk(
      audio,
      opening: TalkOpening.day,
      connect: connect ?? () async => connection,
    );
    await pumpEventQueue();
    return talk;
  }

  /// [talk] kept in the day's entry when it stops.
  void keeping(KapyTalk talk) => DayCallKeeper(
    talk: talk,
    day: today,
    checkIn: checkIn,
    notes: notes,
    onKept: (_) {},
  );

  /// What the call left in the day's entry, under its name.
  String? kept() =>
      checkIn.entryOf(today)?.body.substring(Note.dayEntryBody.length);

  /// Kapy's turn [turn], spoken and done, asking for a change and a new
  /// note as a talk about notes would, which a day's call must never make.
  void kapySays(int turn, String reply) {
    connection.say({'t': 'say', 'turn': turn, 'text': reply});
    connection.say({
      't': 'done',
      'turn': turn,
      'reply': reply,
      'changes': [
        {'note': 0, 'find': 'Suica card', 'replace': 'rail pass'},
      ],
      'newNote': {'title': 'My day', 'body': reply},
      'actions': [
        {
          'do': 'add_task',
          'input': '{"note":"Kyoto in April","text":"Call mum","when":null}',
        },
      ],
      'cut': false,
    });
  }

  /// A whole call: Kapy asks, then the person and Kapy take turns.
  Future<void> talkThrough() async {
    kapySays(1, _kapy[0]);
    for (var i = 0; i < _said.length; i++) {
      connection.say({'t': 'final', 'turn': 2 + i * 2, 'text': _said[i]});
      if (i + 1 < _kapy.length) kapySays(3 + i * 2, _kapy[i + 1]);
    }
    await pumpEventQueue();
  }

  group('the call', () {
    test('opens as the day\'s call and reads none of the notes', () async {
      final ai = await build();
      await dayCall(ai);
      final start = connection.sent.first;
      expect(start['t'], 'start');
      expect(start['opening'], 'day');
      expect(start['lang'], 'hi');
      final context = start['context']! as Map<String, Object?>;
      expect(context['notes'], isEmpty);
      expect(context['target'], isNull);
      expect(context['actions'], isEmpty);
      expect(context['markdownNote'], isTrue);
      expect(context['today'], isNotNull);
    });

    test('a talk about notes still opens as before', () async {
      final ai = await build();
      ai.startTalk(audio, connect: () async => connection);
      await pumpEventQueue();
      expect(connection.sent.first.containsKey('opening'), isFalse);
    });

    test(
      'makes nothing, whatever its answers ask, and keeps no chat',
      () async {
        final ai = await build();
        final talk = await dayCall(ai);
        await talkThrough();
        expect(notes.allNotes.map((note) => (note.id, note.body)), [
          ('kyoto', 'Kyoto in April\nBefore we go\n- [ ] Suica card'),
        ]);
        expect(ai.chats.where((chat) => chat.talk != null), isEmpty);
        expect(talk.lines.every((line) => line.answerId == null), isTrue);
        ai.closeTalk();
        expect(ai.chats.where((chat) => chat.talk != null), isEmpty);
      },
    );

    test('leaves in My day only what the person said, in their words, and '
        'not one of Kapy\'s', () async {
      final ai = await build();
      final talk = await dayCall(ai);
      final kept = <DayCallKept>[];
      DayCallKeeper(
        talk: talk,
        day: today,
        checkIn: checkIn,
        notes: notes,
        onKept: kept.add,
      );
      await talkThrough();
      ai.closeTalk();

      expect(kept, hasLength(1));
      final entry = checkIn.entryOf(today)!;
      expect(entry.id, kept.single.noteId);
      final lines = entry.body.split('\n');
      expect(lines.first, Note.dayEntryTitle);
      final sentences = lines.skip(1).where((line) => line.isNotEmpty);
      expect(sentences, _said);
      for (final sentence in sentences) {
        expect(_said, contains(sentence));
      }
      for (final reply in _kapy) {
        expect(entry.body, isNot(contains(reply)));
      }
      expect(notes.byId('kyoto')!.body, contains('Suica card'));
    });

    test('a call cut off keeps what was said before it', () async {
      final ai = await build();
      final talk = await dayCall(ai);
      DayCallKeeper(
        talk: talk,
        day: today,
        checkIn: checkIn,
        notes: notes,
        onKept: (_) {},
      );
      kapySays(1, _kapy[0]);
      connection.say({'t': 'final', 'turn': 2, 'text': _said[0]});
      connection.say({'t': 'end', 'reason': 'too-long'});
      await pumpEventQueue();
      expect(talk.stopped, isNotNull);
      expect(
        checkIn.entryOf(today)!.body,
        '${Note.dayEntryTitle}\n${_said[0]}',
      );
    });
  });

  test('a call started while one is going keeps the first call\'s words '
      'too', () async {
    final ai = await build();
    final first = await dayCall(ai);
    keeping(first);
    kapySays(1, _kapy[0]);
    connection.say({'t': 'final', 'turn': 2, 'text': _said[0]});
    await pumpEventQueue();

    final again = FakeConnection();
    final second = await dayCall(ai, connect: () async => again);
    keeping(second);
    expect(first.stopped, isNotNull);
    expect(kept(), _said[0]);

    again.say({'t': 'say', 'turn': 1, 'text': _kapy[0]});
    again.say({'t': 'final', 'turn': 2, 'text': _said[1]});
    await pumpEventQueue();
    ai.closeTalk();
    expect(kept(), '${_said[0]}\n\n${_said[1]}');
  });

  group('words the screen showed as heard when the call stops', () {
    test('a sentence still being heard at End is kept', () async {
      final ai = await build();
      final talk = await dayCall(ai);
      keeping(talk);
      kapySays(1, _kapy[0]);
      connection.say({'t': 'partial', 'text': 'And that was my day'});
      await pumpEventQueue();
      ai.closeTalk();
      expect(kept(), 'And that was my day');
    });

    test('words the listener took back are not kept', () async {
      final ai = await build();
      final talk = await dayCall(ai);
      keeping(talk);
      kapySays(1, _kapy[0]);
      connection
        ..say({'t': 'final', 'turn': 2, 'text': 'Work was long.'})
        ..say({'t': 'partial', 'text': 'Hmm'})
        ..say({'t': 'partial', 'text': ''});
      await pumpEventQueue();
      ai.closeTalk();
      expect(kept(), 'Work was long.');
    });

    test('End in the middle of a long sentence ends that turn\'s paragraph '
        'with what was heard of it', () async {
      final ai = await build();
      final talk = await dayCall(ai);
      keeping(talk);
      kapySays(1, _kapy[0]);
      connection
        ..say({'t': 'final', 'turn': 2, 'text': 'Work was long.'})
        ..say({'t': 'partial', 'text': 'And then I'})
        ..say({'t': 'partial', 'text': 'And then I walked home along the'});
      await pumpEventQueue();
      ai.closeTalk();
      expect(kept(), 'Work was long. And then I walked home along the');
    });

    test('the server\'s own last piece is kept once, not again from the '
        'screen', () async {
      final ai = await build();
      final talk = await dayCall(ai);
      keeping(talk);
      kapySays(1, _kapy[0]);
      connection
        ..say({'t': 'partial', 'text': 'That was it'})
        ..say({'t': 'final', 'turn': 2, 'text': 'That was it'})
        ..say({'t': 'end', 'reason': 'too-long'});
      await pumpEventQueue();
      expect(talk.stopped, isNotNull);
      expect(kept(), 'That was it');
    });

    test(
      'a phone call mid-sentence, then carrying on, keeps each word once',
      () async {
        final ai = await build();
        final talk = await dayCall(ai);
        keeping(talk);
        kapySays(1, _kapy[0]);
        connection
          ..say({'t': 'partial', 'text': 'Work was really'})
          // What the server sends as the phone call pauses the talk.
          ..say({'t': 'final', 'turn': 2, 'text': 'Work was really'})
          ..say({'t': 'state', 'state': 'paused'})
          ..say({'t': 'state', 'state': 'listening'})
          ..say({'t': 'partial', 'text': 'long today.'})
          ..say({'t': 'final', 'turn': 3, 'text': 'long today.'});
        await pumpEventQueue();
        ai.closeTalk();
        expect(kept(), 'Work was really\n\nlong today.');
      },
    );

    test(
      'the connection lost for good mid-sentence keeps what was heard',
      () async {
        final ai = await build();
        var calls = 0;
        final talk = await dayCall(
          ai,
          connect: () async {
            if (calls++ == 0) return connection;
            throw const TalkSignedOut();
          },
        );
        keeping(talk);
        connection.say({'t': 'ready', 'usage': _usage, 'talk': 'talk-1'});
        kapySays(1, _kapy[0]);
        connection
          ..say({'t': 'final', 'turn': 2, 'text': 'Work was long.'})
          ..say({'t': 'partial', 'text': 'I walked home'});
        await pumpEventQueue();
        connection.drop();
        await pumpEventQueue();
        expect(talk.stopped, TalkStop.signedOut);
        expect(talk.hearing, isEmpty);
        expect(kept(), 'Work was long. I walked home');
      },
    );
  });

  test('the account\'s notes removed from this device take the call\'s words '
      'with them', () async {
    final ai = await build();
    final talk = await dayCall(ai);
    keeping(talk);
    connection.say({'t': 'ready', 'usage': _usage, 'talk': 'talk-1'});
    connection
      ..say({'t': 'final', 'turn': 2, 'text': 'Work was long.'})
      ..say({'t': 'partial', 'text': 'I walked home'});
    await pumpEventQueue();
    notes.forgetEverything();
    ai.hangUp();
    await pumpEventQueue();
    expect(talk.stopped, isNotNull);
    expect(notes.allNotes, isEmpty);
  });

  group('the words', () {
    TalkLine line(bool kapy, String text, [int turn = 1]) =>
        TalkLine(kapy: kapy, turn: turn, text: text);

    test('are the person\'s finished turns alone, one paragraph each', () {
      expect(
        dayCallWords([
          line(true, 'How was your day?', 1),
          line(false, '  Long.  ', 2),
          line(true, 'Long how?', 3)..cut = true,
          line(false, '', 4),
          line(false, 'Meetings, mostly.', 4),
        ]),
        'Long.\n\nMeetings, mostly.',
      );
    });

    test('pieces of one turn, heard at its pauses, read as one paragraph', () {
      expect(
        dayCallWords([
          line(false, 'Long day.', 2),
          line(false, 'The deck went out at four.', 2),
          line(true, 'That sounds like a lot.', 2),
          line(false, 'Then I walked home.', 4),
        ]),
        'Long day. The deck went out at four.\n\nThen I walked home.',
      );
    });

    test('are nothing when the person said nothing', () {
      expect(dayCallWords([line(true, 'How was your day?')]), isEmpty);
    });
  });

  group('keeping', () {
    late FakeConnection unused;
    late KapyTalk talk;

    setUp(() {
      unused = FakeConnection();
      talk = KapyTalk(
        connect: () async => unused,
        audio: audio,
        host: _NoHost(),
      );
    });

    DayCallKeeper keeper() => DayCallKeeper(
      talk: talk,
      day: today,
      checkIn: checkIn,
      notes: notes,
      onKept: (_) {},
    );

    test('makes the entry when the day has none', () {
      final kept = keeper().keep('A quiet day.')!;
      final entry = notes.byId(kept.noteId)!;
      expect(entry.body, 'My day\nA quiet day.');
      expect(checkIn.entryOf(today)!.id, entry.id);
    });

    test('writes under the name of an entry nobody wrote in', () {
      final made = checkIn.makeEntry(today);
      final kept = keeper().keep('A quiet day.')!;
      expect(kept.noteId, made.id);
      expect(notes.byId(made.id)!.body, 'My day\nA quiet day.');
    });

    test('goes after what was already written', () {
      final made = checkIn.makeEntry(today);
      notes.updateBody(made.id, 'My day\nWrote this at lunch.\n');
      expect(keeper().keep('And then it rained.')!.noteId, made.id);
      expect(
        notes.byId(made.id)!.body,
        'My day\nWrote this at lunch.\n\nAnd then it rained.',
      );
    });

    test('nothing said makes nothing', () {
      expect(keeper().keep(''), isNull);
      expect(checkIn.entryOf(today), isNull);
    });
  });

  group('offering the call', () {
    test('only with Kapy AI on, talking offered, a device that talks and '
        'talk time left', () {
      bool offered({
        bool on = true,
        bool talk = true,
        bool device = true,
        Duration? left = const Duration(minutes: 5),
      }) => dayCallOffered(
        kapyAiOn: on,
        talkOffered: talk,
        deviceTalks: device,
        talkTimeLeft: left,
      );
      expect(offered(), isTrue);
      expect(offered(talk: false), isFalse, reason: 'talking switched off');
      expect(offered(on: false), isFalse);
      expect(offered(device: false), isFalse);
      expect(offered(left: Duration.zero), isFalse);
      expect(offered(left: null), isFalse);
    });

    test('is off until the app knows it is offered', () {
      expect(prefs.callOffered, isFalse);
      expect(checkIn.reminders, isEmpty);
      prefs.isOn = true;
      expect(checkIn.reminders, isNotEmpty);
      for (final question in checkIn.reminders) {
        expect(question.actions, [ReminderAction.write]);
      }
    });

    test('puts Call Kapy beside Write on every question while it is', () {
      prefs
        ..isOn = true
        ..callOffered = true;
      for (final question in checkIn.reminders) {
        expect(question.actions, [ReminderAction.write, ReminderAction.call]);
        expect(question.body, isEmpty);
      }
      prefs.callOffered = false;
      for (final question in checkIn.reminders) {
        expect(question.actions, [ReminderAction.write]);
      }
    });

    test('a pressed Call Kapy comes back as the call', () {
      expect(ReminderAction.ofId('call'), ReminderAction.call);
      expect(ReminderAction.call.label, 'Call Kapy');
    });
  });

  group('what a call that stopped says', () {
    test('no connection says so plainly, and offers to try again', () {
      final said = dayCallProblem(TalkStop.offline, null)!;
      expect(said.title, 'Kapy can’t be reached right now');
      expect(said.line, isEmpty);
      expect(said.way, KapyTalkWayOn.again);
      expect(dayCallWayLabel(said.way!), 'Try again');
    });

    test('says what was said is in My day only when something was', () {
      expect(dayCallProblem(TalkStop.lost, null)!.line, isEmpty);
      expect(
        dayCallProblem(TalkStop.lost, null, said: true)!.line,
        'What you said is in My day.',
      );
    });

    test('never suggests typing to Kapy', () {
      for (final stop in TalkStop.values) {
        final said = dayCallProblem(stop, null);
        if (said == null) continue;
        expect(said.line, isNot(contains('type')), reason: '$stop');
      }
    });

    test('talking switched off, the microphone and the time each say what '
        'is missing', () {
      expect(dayCallProblem(TalkStop.notOffered, null), isNotNull);
      expect(dayCallProblem(TalkStop.microphoneDenied, null), isNotNull);
      expect(
        dayCallProblem(TalkStop.usedUp, null)!.title,
        'Your talk time is used up',
      );
    });
  });
}

class _NoHost implements TalkHost {
  @override
  String? get lang => null;

  @override
  Map<String, Object?> context(String heard) => const {};

  @override
  Future<String?> answered(String question, TalkDone done) async => null;

  @override
  Future<void> heardOnly(String answerId, String heard) async {}
}
