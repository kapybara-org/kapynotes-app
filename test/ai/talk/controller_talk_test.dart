import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kapy_notes/ai/kapy_ai_controller.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/ai/talk/kapy_talk.dart';
import 'package:kapy_notes/ai/talk/talk_hearing.dart';
import 'package:kapy_notes/audio/in_app_sound.dart';
import 'package:kapy_notes/audio/voice_recorder.dart';
import 'package:record/record.dart';
import 'package:kapy_notes/billing/billing.dart';
import 'package:kapy_notes/calc/engine.dart';
import 'package:kapy_notes/data/notes_store.dart';
import 'package:kapy_notes/mcp/mcp_library.dart';
import 'package:kapy_notes/sync/key_store.dart';

import '../../billing/billing_fakes.dart';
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

  Future<KapyAiController> build({
    Billing? billing,
    String? Function()? token,
  }) async {
    final ai = KapyAiController(
      store: store,
      notes: notes,
      device: FakeDeviceModel(),
      billing: billing ?? await billingOn(pro: true),
      token: token ?? () => 'session-token',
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
    'sensitivity changes the running call and sticks for the next one',
    () async {
      final ai = await build();
      expect(ai.talkSensitivity, TalkSensitivity.normal);
      await started(ai);
      bool heard() {
        connection.sound.clear();
        audio.mic.add(sound(500));
        audio.mic.add(sound(300, -52));
        return connection.sound.any((chunk) => chunk.any((byte) => byte != 0));
      }

      expect(heard(), isFalse);
      ai.talkSensitivity = TalkSensitivity.high;
      expect(heard(), isTrue);
      ai.hangUp();
      await pumpEventQueue();
      connection = FakeConnection();
      audio = FakeAudio();
      final next = await build();
      expect(next.talkSensitivity, TalkSensitivity.high);
      await started(next);
      expect(heard(), isTrue);
      next.hangUp();
    },
  );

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

  void answer() {
    connection
      ..say({'t': 'final', 'turn': 1, 'text': 'What is in Kyoto?'})
      ..say({
        't': 'done',
        'turn': 1,
        'reply': 'A Suica card to buy.',
        'changes': [],
        'newNote': null,
        'actions': [],
        'cut': false,
      });
  }

  test('hanging up ends the call, says which chat keeps it and leaves the '
      'chat on screen as it is', () async {
    final ai = await build();
    final talk = await started(ai);
    expect(ai.inCall, isTrue);
    expect(inAppSound.callOn, isTrue);
    answer();
    await pumpEventQueue();
    ai.newChat();
    final kept = ai.chats.firstWhere((chat) => chat.talk != null).id;
    expect(ai.hangUp(), kept);
    expect(ai.current, isNull);
    expect(ai.talk, isNull);
    expect(ai.inCall, isFalse);
    // Close has answered, a moment later: the call still held the sound
    // until then.
    await pumpEventQueue();
    expect(inAppSound.callOn, isFalse);
    expect(talk.stopped, TalkStop.ended);
    expect(ai.hangUp(), isNull);
  });

  test('the call’s chat opens while the call goes on, and a new one before '
      'there is one', () async {
    final ai = await build();
    final talk = await started(ai);
    ai.openTalkChat();
    expect(ai.current, isNull);
    answer();
    await pumpEventQueue();
    ai.openTalkChat();
    expect(ai.current?.talk, isNotNull);
    expect(talk.stopped, isNull);
    expect(ai.talk, talk);
  });

  test('switching Kapy AI off ends the call', () async {
    final ai = await build();
    final talk = await started(ai);
    ai.enabled = false;
    expect(talk.stopped, TalkStop.ended);
    expect(ai.talk, isNull);
  });

  test('signing out ends the call', () async {
    final session = FakeSession()..signIn('user-1');
    final ai = await build(
      billing: billingFor(session, FakeBillingApi()),
      token: () => session.userId == null ? null : 'session-token',
    );
    final talk = await started(ai);
    expect(talk.stopped, isNull);
    session.signOut();
    await pumpEventQueue();
    expect(talk.stopped, TalkStop.ended);
    expect(ai.talk, isNull);
  });

  test('while a recording plays aloud the call hears nothing, and hears '
      'again once all of them stopped', () async {
    final ai = await build();
    final talk = await started(ai);
    final one = Object(), other = Object();
    addTearDown(() {
      inAppSound
        ..plays(one, false)
        ..plays(other, false);
    });
    inAppSound.plays(one, true);
    await pumpEventQueue();
    expect(talk.silent, isTrue);
    expect(talk.muted, isFalse);
    expect(connection.sent.last, {'t': 'mute', 'muted': true});
    inAppSound
      ..plays(other, true)
      ..plays(one, false);
    await pumpEventQueue();
    expect(talk.silent, isTrue);
    inAppSound.plays(other, false);
    await pumpEventQueue();
    expect(talk.silent, isFalse);
    expect(connection.sent.last, {'t': 'mute', 'muted': false});
  });

  test('a call started while a recording plays starts held off', () async {
    final ai = await build();
    final one = Object();
    addTearDown(() => inAppSound.plays(one, false));
    inAppSound.plays(one, true);
    await pumpEventQueue();
    final talk = await started(ai);
    expect(talk.heldOff, isTrue);
    inAppSound.plays(one, false);
    await pumpEventQueue();
    expect(talk.heldOff, isFalse);
  });

  test('while anything in the app records the call gives way, and hears again '
      'once all of it stopped', () async {
    final ai = await build();
    final talk = await started(ai);
    final note = Object(), meeting = Object();
    addTearDown(() {
      inAppSound
        ..records(note, false)
        ..records(meeting, false);
    });
    inAppSound.records(note, true);
    // At once: the recorder opens the microphone next.
    expect(talk.recording, isTrue);
    expect(connection.sent.last, {'t': 'mute', 'muted': true});
    inAppSound
      ..records(meeting, true)
      ..records(note, false);
    await pumpEventQueue();
    expect(talk.recording, isTrue);
    inAppSound.records(meeting, false);
    await pumpEventQueue();
    expect(talk.recording, isFalse);
    expect(talk.stopped, isNull);
    expect(connection.sent.last, {'t': 'mute', 'muted': false});
  });

  test('a recording that starts as a call does still goes first', () async {
    final ai = await build();
    final one = Object();
    addTearDown(() => inAppSound.records(one, false));
    inAppSound.records(one, true);
    final talk = await started(ai);
    expect(talk.recording, isTrue);
    expect(talk.silent, isTrue);
    inAppSound.records(one, false);
    await pumpEventQueue();
    expect(talk.silent, isFalse);
  });

  test('End, then at once a new call, waits until the last one has let the '
      'sound go', () async {
    final ai = await build();
    final first = _LateClose();
    addTearDown(() async {
      if (!first.gate.isCompleted) first.gate.complete();
      await pumpEventQueue();
    });
    ai.startTalk(first, connect: () async => connection);
    await pumpEventQueue();
    ai.hangUp();
    expect(inAppSound.callOn, isTrue);

    final next = _CountingAudio();
    ai.startTalk(next, connect: () async => connection);
    await pumpEventQueue();
    expect(next.hears, 0);

    first.gate.complete();
    await pumpEventQueue();
    expect(next.hears, 1);
    expect(inAppSound.callOn, isTrue);
  });

  test('End, then at once a voice note, waits until the call has let the '
      'sound go', () async {
    final ai = await build();
    final first = _LateClose();
    addTearDown(() async {
      if (!first.gate.isCompleted) first.gate.complete();
      await pumpEventQueue();
    });
    ai.startTalk(first, connect: () async => connection);
    await pumpEventQueue();
    ai.hangUp();

    final platform = _HeldRecordPlatform();
    final original = RecordPlatform.instance;
    RecordPlatform.instance = platform;
    addTearDown(() => RecordPlatform.instance = original);
    final recorder = VoiceRecorder();
    addTearDown(recorder.dispose);

    final starting = recorder.start('${Directory.systemTemp.path}/held.m4a');
    await pumpEventQueue();
    expect(platform.path, isNull);

    first.gate.complete();
    await starting;
    expect(platform.path, isNotNull);
    expect(inAppSound.callOn, isFalse);
  });

  test('End, then a voice note, starts though close failed', () async {
    final ai = await build();
    ai.startTalk(_ThrowingClose(), connect: () async => connection);
    await pumpEventQueue();
    ai.hangUp();
    await pumpEventQueue();

    final platform = _HeldRecordPlatform();
    final original = RecordPlatform.instance;
    RecordPlatform.instance = platform;
    addTearDown(() => RecordPlatform.instance = original);
    final recorder = VoiceRecorder();
    addTearDown(recorder.dispose);

    await recorder.start('${Directory.systemTemp.path}/failed-close.m4a');
    expect(platform.path, isNotNull);
    expect(inAppSound.callOn, isFalse);
  });

  test('End, then a voice note, starts though close never answers', () async {
    final ai = await build();
    ai.startTalk(_SilentClose(), connect: () async => connection);
    await pumpEventQueue();
    ai.hangUp();

    final platform = _HeldRecordPlatform();
    final original = RecordPlatform.instance;
    RecordPlatform.instance = platform;
    addTearDown(() => RecordPlatform.instance = original);
    final recorder = VoiceRecorder();
    addTearDown(recorder.dispose);

    final starting = recorder.start(
      '${Directory.systemTemp.path}/silent-close.m4a',
    );
    await pumpEventQueue();
    expect(platform.path, isNull);

    await starting;
    expect(platform.path, isNotNull);
    expect(inAppSound.callOn, isFalse);
  });
}

/// A call's sound whose close answers only once [gate] completes.
class _LateClose extends FakeAudio {
  final Completer<void> gate = Completer<void>();

  @override
  Future<void> close({Uint8List? tone}) async {
    await gate.future;
    await super.close(tone: tone);
  }
}

/// A call's sound whose close fails.
class _ThrowingClose extends FakeAudio {
  @override
  Future<void> close({Uint8List? tone}) async {
    throw StateError('close failed');
  }
}

/// A call's sound whose close never answers.
class _SilentClose extends FakeAudio {
  @override
  Future<void> close({Uint8List? tone}) => Completer<void>().future;
}

class _CountingAudio extends FakeAudio {
  int hears = 0;

  @override
  Future<Stream<Uint8List>> hear() async {
    hears++;
    return super.hear();
  }
}

/// As far as a voice note reaches the record plugin.
class _HeldRecordPlatform extends RecordPlatform {
  String? path;

  @override
  Future<void> create(String recorderId) async {}

  @override
  Future<void> start(
    String recorderId,
    RecordConfig config, {
    required String path,
  }) async {
    this.path = path;
  }

  @override
  Future<bool> isRecording(String recorderId) async => false;

  @override
  Future<Amplitude> getAmplitude(String recorderId) async =>
      Amplitude(current: -40, max: -40);

  @override
  Stream<RecordState> onStateChanged(String recorderId) => const Stream.empty();

  @override
  Future<void> dispose(String recorderId) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
