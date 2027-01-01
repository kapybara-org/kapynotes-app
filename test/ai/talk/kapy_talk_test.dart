import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/talk/kapy_talk.dart';
import 'package:kapy_notes/ai/talk/call_feedback.dart';
import 'package:kapy_notes/data/local_store.dart';
import 'package:kapy_notes/ai/talk/talk_audio.dart';
import 'package:kapy_notes/ai/talk/talk_protocol.dart';
import 'package:kapy_notes/ai/talk/talk_ring.dart';
import 'package:kapy_notes/ai/talk/talk_socket.dart';

import 'talk_fakes.dart';

class _Speaker extends FakeAudio {
  final samples = <int>[];

  @override
  void play(int turn, Uint8List pcm) {
    if (turn != talkToneTurn) samples.addAll(Int16List.sublistView(pcm));
    super.play(turn, pcm);
  }
}

class FakeHost implements TalkHost {
  final asked = <String>[];
  final answers = <(String, TalkDone)>[];

  /// While set, the next context includes one hidden note.
  bool hiddenOpen = false;

  @override
  String? lang = 'en';

  @override
  Map<String, Object?> context(String heard) {
    asked.add(heard);
    return {
      'notes': [
        if (heard.contains('groceries'))
          {
            'title': 'Groceries',
            'text': '- [ ] milk',
            'edited': '2026-12-20T10:00:00.000Z',
          },
        if (hiddenOpen)
          {
            'title': 'Private',
            'text': 'a hidden note',
            'edited': '2026-12-20T10:00:00.000Z',
            'hidden': true,
          },
      ],
      'target': null,
      'markdownNote': true,
    };
  }

  @override
  Future<String?> answered(String question, TalkDone done) async {
    answers.add((question, done));
    return 'answer-${answers.length}';
  }

  final heard = <(String, String)>[];

  @override
  Future<void> heardOnly(String answerId, String heard) async =>
      this.heard.add((answerId, heard));
}

const usage = {
  'usedSeconds': 0,
  'quotaSeconds': 0,
  'creditSeconds': 1740,
  'proSeconds': 0,
  'period': 'balance',
};

void main() {
  late FakeConnection connection;
  late FakeAudio audio;
  late FakeHost host;
  KapyTalk talk({TalkConnector? connect, String? voice}) => KapyTalk(
    connect: connect ?? () async => connection,
    audio: audio,
    host: host,
    voice: voice,
  );

  setUp(() {
    connection = FakeConnection();
    audio = FakeAudio();
    host = FakeHost();
  });

  test('only a connected call asks once, on hang-up or a remote end', () async {
    final feedback = CallFeedback(
      LocalStore(fileName: 'call-test.json'),
      userId: () => 'owner',
      token: () => null,
    );
    final it = talk();
    await it.start();
    expect(feedback.ended(it), isNull);
    expect(feedback.ended(null), isNull);
    connection.say({'t': 'ready', 'usage': usage});
    expect(feedback.ended(it), isNull);
    expect(feedback.ended(null), 'owner');
    expect(feedback.ended(it), isNull);
    await it.end();
    expect(feedback.ended(it), 'owner');
    expect(feedback.ended(null), isNull);
  });

  test('a server goodbye followed by close ends normally and asks once', () {
    fakeAsync((async) {
      final feedback = CallFeedback(
        LocalStore(fileName: 'call-test.json'),
        userId: () => 'owner',
        token: () => null,
      );
      var connects = 0;
      final it = talk(
        connect: () async {
          connects++;
          return connection;
        },
      );
      unawaited(it.start());
      async.flushMicrotasks();
      connection.say({'t': 'ready', 'usage': usage});
      expect(feedback.ended(it), isNull);
      connection.say({'t': 'end', 'reason': 'ended', 'usage': usage});
      connection.drop();
      async.elapse(const Duration(seconds: 65));
      expect(connects, 1);
      expect(it.stopped, TalkStop.ended);
      expect(audio.closingTone, isNull);
      expect(feedback.ended(it), 'owner');
      expect(feedback.ended(it), isNull);
    });
  });

  test(
    'a mute drops sound not yet sent, and nothing said while muted goes out',
    () async {
      final it = talk();
      await it.start();
      connection.say({'t': 'ready', 'usage': usage});
      // 40 ms is held, not yet a voice. Mute drops it. What is said while
      // muted never goes out either.
      audio.mic.add(sound(40, -20));
      it.mute(true);
      audio.mic.add(sound(500, -20));
      it.mute(false);
      audio.mic.add(sound(500));
      expect(
        connection.sound.expand((bytes) => bytes).every((v) => v == 0),
        isTrue,
      );
      await it.end();
    },
  );

  test(
    'starts with the language and the context, then sends what the microphone hears',
    () async {
      final it = talk();
      await it.start();
      expect(connection.sent.first, {
        't': 'start',
        'lang': 'en',
        'context': host.context(''),
      });
      connection.say({'t': 'ready', 'usage': usage});
      expect(it.phase, TalkPhase.listening);
      expect(it.usage!.secondsLeft, 1740);
      audio.mic.add(Uint8List(640));
      expect(connection.sound, hasLength(1));
    },
  );

  test(
    'rings while it connects, never sends the ring, and names a voice only when one is picked',
    () async {
      final it = talk();
      await it.start();
      expect(it.phase, TalkPhase.opening);
      expect(audio.ringing, talkRingPcm());
      audio.mic.add(Uint8List(640));
      expect(connection.sound, [Uint8List(640)]);
      connection.say({'t': 'ready', 'usage': usage});
      expect(audio.ringing, isNull);
      expect(it.phase, TalkPhase.listening);
      expect(connection.sent.first.containsKey('voice'), isFalse);
      await it.end();

      connection.sent.clear();
      final voiced = talk(voice: talkVoices.keys.last);
      await voiced.start();
      expect(connection.sent.first['voice'], talkVoices.keys.last);
      await voiced.end();
    },
  );

  test(
    'a whole turn: heard, answered aloud, then made, with the answer kept',
    () async {
      final it = talk();
      await it.start();
      connection.say({'t': 'ready', 'usage': usage});
      connection.say({'t': 'partial', 'text': 'Add eggs'});
      expect(it.hearing, 'Add eggs');
      connection.say({
        't': 'final',
        'turn': 1,
        'text': 'Add eggs to my groceries.',
      });
      expect(it.hearing, '');
      connection.say({'t': 'state', 'state': 'thinking'});
      expect(it.phase, TalkPhase.thinking);
      connection.say({'t': 'say', 'turn': 1, 'text': 'Done, I added eggs.'});
      connection.voiceIn.add((turn: 1, pcm: Uint8List(4800)));
      connection.say({'t': 'state', 'state': 'speaking'});
      connection.say({'t': 'say', 'turn': 1, 'text': 'Anything else?'});
      expect(it.lines.map((line) => (line.kapy, line.text)), [
        (false, 'Add eggs to my groceries.'),
        (true, 'Done, I added eggs. Anything else?'),
      ]);
      expect(audio.played, {1: 4800});
      connection.say({
        't': 'done',
        'turn': 1,
        'reply': 'Done, I added eggs. Anything else?',
        'changes': [],
        'newNote': null,
        'actions': [
          {'do': 'add_task', 'input': '{"note":"Groceries","text":"eggs"}'},
        ],
        'cut': false,
      });
      await pumpEventQueue();
      expect(host.answers.single.$1, 'Add eggs to my groceries.');
      expect(host.answers.single.$2.actions.single.name, 'add_task');
      expect(it.lines.last.answerId, 'answer-1');
    },
  );

  test(
    'cutting in stops the voice at once and tells the server how much was heard, and a cut answer keeps only what was heard',
    () async {
      final it = talk();
      await it.start();
      connection.say({'t': 'ready', 'usage': usage});
      connection.say({
        't': 'final',
        'turn': 1,
        'text': 'Tell me about Lisbon.',
      });
      connection.say({
        't': 'say',
        'turn': 1,
        'text': 'Your trip is four nights.',
      });
      connection.say({'t': 'stop', 'turn': 1});
      expect(audio.stopped, [1]);
      await pumpEventQueue();
      expect(connection.sent.last, {'t': 'played', 'turn': 1, 'ms': 1250});
      connection.say({
        't': 'done',
        'turn': 1,
        'reply': 'Your trip',
        'changes': [],
        'newNote': null,
        'actions': [],
        'cut': true,
      });
      await pumpEventQueue();
      expect(host.answers.single.$1, 'Tell me about Lisbon.');
      expect(host.answers.single.$2.reply, 'Your trip');
      expect(host.answers.single.$2.actions, isEmpty);
      expect(it.lines.last.cut, isTrue);
      expect(it.lines.last.text, 'Your trip');
      expect(it.lines.last.answerId, 'answer-1');
    },
  );

  test(
    'a phone call pauses the talk at once: Kapy is silent, nothing is heard, '
    'and one tap carries on',
    () async {
      final it = talk();
      await it.start();
      connection.say({'t': 'ready', 'usage': usage});
      connection.say({'t': 'state', 'state': 'speaking'});
      audio.pressed.add(TalkPress.call);
      expect(connection.sent.last, {'t': 'pause'});
      expect(it.phase, TalkPhase.paused);
      expect(it.pausedForCall, isTrue);
      expect(audio.outside.last, TalkOutside.callPaused);
      // The server stops the answer, says listening, then paused: the talk
      // stays paused for the call.
      connection.say({'t': 'state', 'state': 'listening'});
      expect(it.phase, TalkPhase.paused);
      final sent = connection.sound.length;
      audio.mic.add(Uint8List(640));
      expect(connection.sound, hasLength(sent));
      // A second ring changes nothing.
      audio.pressed.add(TalkPress.call);
      expect(connection.kinds.where((kind) => kind == 'pause'), hasLength(1));
      await it.resume();
      expect(audio.carriedOn, 1);
      expect(connection.sent.last, {'t': 'resume'});
      expect(it.pausedForCall, isFalse);
      connection.say({'t': 'state', 'state': 'listening'});
      expect(it.phase, TalkPhase.listening);
      audio.mic.add(Uint8List(640));
      expect(connection.sound, hasLength(sent + 1));
      await it.end();
    },
  );

  test(
    'a call that takes the sound before the talk is ready keeps it paused '
    'through ready and the server\'s own paused, and shows it so outside',
    () async {
      final it = talk();
      await it.start();
      audio.pressed.add(TalkPress.call);
      expect(connection.sent.last, {'t': 'pause'});
      connection.say({'t': 'ready', 'usage': usage});
      connection.say({'t': 'state', 'state': 'paused'});
      expect(it.pausedForCall, isTrue);
      expect(it.phase, TalkPhase.paused);
      expect(audio.outside, isNot(contains(TalkOutside.listening)));
      expect(audio.outside.last, TalkOutside.callPaused);
      await it.end();
    },
  );

  test('carrying on while the phone still holds the sound for the call keeps '
      'the talk paused for it, and a later tap carries on', () async {
    final it = talk();
    await it.start();
    connection.say({'t': 'ready', 'usage': usage});
    audio.pressed.add(TalkPress.call);
    audio.soundBack = false;
    await it.resume();
    expect(connection.kinds, isNot(contains('resume')));
    expect(it.pausedForCall, isTrue);
    expect(it.phase, TalkPhase.paused);
    final sent = connection.sound.length;
    audio.mic.add(Uint8List(640));
    expect(connection.sound, hasLength(sent));
    // The sound failing to come back leaves it paused, not stuck.
    audio.carryOnError = StateError('the sound would not come back');
    await it.resume();
    expect(connection.kinds, isNot(contains('resume')));
    expect(it.pausedForCall, isTrue);
    audio
      ..carryOnError = null
      ..soundBack = true;
    await it.resume();
    expect(connection.sent.last, {'t': 'resume'});
    expect(it.pausedForCall, isFalse);
    await it.end();
  });

  test('a microphone that sends nothing for five seconds is said to be '
      'unheard until it sends again, and never while muted', () {
    fakeAsync((async) {
      final it = talk();
      unawaited(it.start());
      async.flushMicrotasks();
      connection.say({'t': 'ready', 'usage': usage});
      async.elapse(const Duration(milliseconds: 4500));
      expect(it.cannotHear, isFalse);
      async.elapse(const Duration(seconds: 1));
      expect(it.cannotHear, isTrue);
      // Silence is still sound coming: a room is heard.
      audio.mic.add(Uint8List(640));
      async.elapse(const Duration(seconds: 1));
      expect(it.cannotHear, isFalse);
      it.mute(true);
      async.elapse(const Duration(seconds: 10));
      expect(it.cannotHear, isFalse);
      it.mute(false);
      async.elapse(const Duration(seconds: 6));
      expect(it.cannotHear, isTrue);
      audio.pressed.add(TalkPress.call);
      async.elapse(const Duration(seconds: 1));
      expect(it.cannotHear, isFalse);
      unawaited(it.end());
      async.flushMicrotasks();
    });
  });

  test('a microphone that sends nothing is said to be unheard while Kapy '
      'thinks or speaks too', () {
    fakeAsync((async) {
      final it = talk();
      unawaited(it.start());
      async.flushMicrotasks();
      connection.say({'t': 'ready', 'usage': usage});
      for (final state in ['thinking', 'speaking']) {
        audio.mic.add(Uint8List(640));
        async.elapse(const Duration(seconds: 1));
        connection.say({'t': 'state', 'state': state});
        async.flushMicrotasks();
        expect(it.phase.name, state);
        expect(it.cannotHear, isFalse);
        async.elapse(const Duration(seconds: 6));
        expect(it.cannotHear, isTrue, reason: state);
      }
      unawaited(it.end());
      async.flushMicrotasks();
    });
  });

  group('a voice over Kapy', () {
    Uint8List mic(int ms, {bool voice = false}) {
      final samples = Int16List(ms * 16);
      for (var i = 0; i < samples.length; i++) {
        samples[i] = voice
            ? (3000 *
                      (1 + 0.35 * math.sin(i / 160)) *
                      math.sin(i * math.pi / 40))
                  .round()
            : 0;
      }
      return Uint8List.sublistView(samples);
    }

    void hear(Uint8List sound) {
      for (var at = 0; at < sound.length; at += 640) {
        audio.mic.add(Uint8List.sublistView(sound, at, at + 640));
      }
    }

    Future<KapyTalk> speaking(FakeAsync async) async {
      final it = talk();
      unawaited(it.start());
      async.flushMicrotasks();
      connection.say({'t': 'ready', 'usage': usage});
      connection.say({'t': 'state', 'state': 'speaking'});
      connection.voiceIn.add((turn: 1, pcm: Uint8List(24000 * 2 * 5)));
      hear(mic(500));
      return it;
    }

    for (final noise in [true, false]) {
      test(
        'steady playback through ${noise ? "noise" : "a pulsing tone"} without words',
        () {
          fakeAsync((async) {
            final speaker = _Speaker();
            audio = speaker;
            final it = talk();
            unawaited(it.start());
            async.flushMicrotasks();
            connection.say({'t': 'ready', 'usage': usage});
            final pcm = Int16List(48000)..fillRange(0, 48000, 8000);
            connection.voiceIn.add((turn: 0, pcm: Uint8List.sublistView(pcm)));
            hear(mic(500));
            final random = math.Random(42);
            final hiss = Int16List.fromList(
              List.generate(3200, (_) => random.nextInt(8001) - 4000),
            );
            hear(noise ? Uint8List.sublistView(hiss) : mic(200, voice: true));
            connection.say({'t': 'partial', 'text': ' '});
            connection.say({'t': 'partial', 'text': '…'});
            async.elapse(const Duration(milliseconds: 500));
            expect(speaker.samples.reduce(math.min), 8000);
            hear(mic(700));
            async.elapse(const Duration(seconds: 2));
            expect(speaker.samples, orderedEquals(pcm));
            unawaited(it.end());
            async.flushMicrotasks();
          });
        },
      );
    }

    test('a cough never turns Kapy down and late words cannot revive it', () {
      fakeAsync((async) {
        late KapyTalk it;
        speaking(async).then((value) => it = value);
        async.flushMicrotasks();
        hear(mic(40, voice: true));
        expect(it.turnedDown, isFalse);
        hear(mic(20, voice: true));
        expect(it.turnedDown, isFalse);
        hear(mic(680));
        expect(it.turnedDown, isFalse);
        hear(mic(20));
        connection.say({'t': 'partial', 'text': 'late'});
        expect(it.turnedDown, isFalse);
        expect(audio.stopped, isEmpty);
        unawaited(it.end());
        async.flushMicrotasks();
      });
    });

    test(
      'a stale sound cannot turn down a later word when mic frames stop',
      () {
        fakeAsync((async) {
          late KapyTalk it;
          speaking(async).then((value) => it = value);
          async.flushMicrotasks();
          hear(mic(100, voice: true));
          async.elapse(const Duration(milliseconds: 750));
          connection.say({'t': 'partial', 'text': 'wait'});
          expect(it.turnedDown, isFalse);
          unawaited(it.end());
          async.flushMicrotasks();
        });
      },
    );

    test('words keep Kapy down until the server stops it', () {
      fakeAsync((async) {
        late KapyTalk it;
        speaking(async).then((value) => it = value);
        async.flushMicrotasks();
        hear(mic(40, voice: true));
        connection.say({'t': 'partial', 'text': 'wait'});
        expect(it.turnedDown, isFalse);
        hear(mic(20, voice: true));
        expect(it.turnedDown, isFalse);
        connection.say({'t': 'partial', 'text': 'रुको'});
        expect(it.turnedDown, isTrue);
        hear(mic(1000));
        expect(it.turnedDown, isTrue);
        connection.say({'t': 'stop', 'turn': 1});
        expect(it.turnedDown, isFalse);
        expect(audio.stopped, [1]);
        unawaited(it.end());
        async.flushMicrotasks();
      });
    });

    test(
      'confirmed speech turns down only this answer, even if the microphone stalls',
      () {
        fakeAsync((async) {
          final speaker = _Speaker();
          audio = speaker;
          final it = talk();
          unawaited(it.start());
          async.flushMicrotasks();
          connection.say({'t': 'ready', 'usage': usage});
          final pcm = Int16List(72000)..fillRange(0, 72000, 8000);
          void play(int turn) => connection.voiceIn.add((
            turn: turn,
            pcm: Uint8List.sublistView(pcm),
          ));
          play(1);
          hear(mic(500));
          hear(mic(100, voice: true));
          connection.say({'t': 'partial', 'text': 'wait'});
          async.elapse(const Duration(milliseconds: 500));
          expect(speaker.samples.last, 2000);
          async.elapse(const Duration(milliseconds: 1200));
          expect(speaker.samples.last, 8000);
          hear(mic(100, voice: true));
          connection.say({'t': 'partial', 'text': 'wait'});
          async.elapse(const Duration(milliseconds: 300));
          expect(speaker.samples.last, 2000);
          connection.say({'t': 'stop', 'turn': 1});
          speaker.samples.clear();
          play(2);
          expect(speaker.samples, isNotEmpty);
          expect(speaker.samples, everyElement(8000));
          unawaited(it.end());
          async.flushMicrotasks();
        });
      },
    );

    test('nothing turns Kapy down while it is silent, or while muted', () {
      fakeAsync((async) {
        final it = talk();
        unawaited(it.start());
        async.flushMicrotasks();
        connection.say({'t': 'ready', 'usage': usage});
        hear(mic(500));
        hear(mic(200, voice: true));
        expect(it.turnedDown, isFalse);
        connection.voiceIn.add((turn: 1, pcm: Uint8List(24000 * 2 * 5)));
        it.mute(true);
        hear(mic(200, voice: true));
        expect(it.turnedDown, isFalse);
        unawaited(it.end());
        async.flushMicrotasks();
      });
    });
  });

  test(
    'a speed picked during a talk goes to the server and is remembered, and the next talk starts at it',
    () async {
      final picked = <double>[];
      final it = KapyTalk(
        connect: () async => connection,
        audio: audio,
        host: host,
        onSpeed: picked.add,
      );
      await it.start();
      expect(connection.kinds, ['start']);
      expect(it.speed, 1);
      it.setSpeed(1.5);
      it.setSpeed(1.5);
      expect(connection.sent.last, {'t': 'speed', 'speed': 1.5});
      expect(connection.kinds.where((kind) => kind == 'speed'), hasLength(1));
      expect(picked, [1.5]);
      expect(it.speed, 1.5);
      await it.end();

      final next = FakeConnection();
      final again = KapyTalk(
        connect: () async => next,
        audio: FakeAudio(),
        host: host,
        speed: 1.5,
      );
      await again.start();
      expect(next.kinds, ['start', 'speed']);
      expect(next.sent.last, {'t': 'speed', 'speed': 1.5});
      expect(again.speed, 1.5);
      await again.end();
    },
  );

  test(
    'while the person talks, the notes for what they say go ahead of their turn, once they settle',
    () {
      fakeAsync((async) {
        final it = talk();
        unawaited(it.start());
        async.flushMicrotasks();
        connection.say({'t': 'ready', 'usage': usage});
        connection.say({'t': 'partial', 'text': 'add milk to'});
        connection.say({'t': 'partial', 'text': 'add milk to my groceries'});
        async.elapse(const Duration(milliseconds: 99));
        expect(connection.kinds, ['start']);
        async.elapse(const Duration(milliseconds: 1));
        expect(connection.kinds, ['start', 'context']);
        expect(host.asked.last, 'add milk to my groceries');
        // The same notes again are not sent again.
        connection.say({
          't': 'partial',
          'text': 'add milk to my groceries list',
        });
        async.elapse(const Duration(seconds: 1));
        expect(connection.kinds, ['start', 'context']);
      });
    },
  );

  test(
    'muted, no sound goes and the talk says it is alive every few seconds',
    () {
      fakeAsync((async) {
        final it = talk();
        unawaited(it.start());
        async.flushMicrotasks();
        it.mute(true);
        audio.mic.add(Uint8List(640));
        expect(connection.sound, isEmpty);
        expect(connection.sent.last, {'t': 'mute', 'muted': true});
        // Every two seconds, so the server sees within five that the
        // connection is alive.
        async.elapse(const Duration(seconds: 11));
        expect(connection.kinds.where((kind) => kind == 'alive'), hasLength(5));
        it.mute(false);
        audio.mic.add(Uint8List(640));
        expect(connection.sound, hasLength(1));
      }, initialTime: DateTime(2026, 12, 26));
    },
  );

  test('held off while a recording plays, it stays muted for whoever muted '
      'it, and the server is told once', () async {
    final it = talk();
    await it.start();
    int told() => connection.kinds.where((kind) => kind == 'mute').length;
    it.holdOff(true);
    audio.mic.add(Uint8List(640));
    expect(connection.sound, isEmpty);
    expect(told(), 1);
    it.mute(true);
    expect(told(), 1);
    it.holdOff(false);
    expect(it.silent, isTrue);
    expect(told(), 1);
    it.mute(false);
    expect(connection.sent.last, {'t': 'mute', 'muted': false});
    audio.mic.add(Uint8List(640));
    expect(connection.sound, hasLength(1));
    await it.end();
  });

  test('while the app records, Kapy stops at once and hears nothing, and the '
      'answer stays whole in the chat', () async {
    final it = talk();
    await it.start();
    connection
      ..say({'t': 'ready', 'usage': usage})
      ..say({'t': 'final', 'turn': 1, 'text': 'How long is my trip?'})
      ..say({'t': 'state', 'state': 'speaking'})
      ..say({'t': 'say', 'turn': 1, 'text': 'Your trip is four nights.'})
      ..voiceIn.add((turn: 1, pcm: Uint8List(48000)));
    final said = audio.played[1]!;
    expect(said, lessThan(48000));

    it.giveWay(true);
    expect(audio.stopped, [1]);
    expect(it.recording, isTrue);
    expect(it.silent, isTrue);
    expect(it.muted, isFalse);
    expect(it.showsMuted, isTrue);
    expect(audio.outside.last, TalkOutside.muted);
    expect(connection.sent.last, {'t': 'mute', 'muted': true});
    audio.mic.add(Uint8List(640));
    connection
      ..voiceIn.add((turn: 1, pcm: Uint8List(4800)))
      ..voiceIn.add((turn: 2, pcm: Uint8List(4800)))
      ..say({
        't': 'done',
        'turn': 1,
        'reply': 'Your trip is four nights.',
        'changes': [],
        'newNote': null,
        'actions': [],
      });
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(connection.sound, isEmpty);
    expect(audio.played, {1: said});
    expect(host.answers.single.$2.reply, 'Your trip is four nights.');
    expect(it.stopped, isNull);

    connection.say({'t': 'state', 'state': 'listening'});
    it.giveWay(false);
    expect(it.silent, isFalse);
    expect(it.showsMuted, isFalse);
    expect(audio.outside.last, TalkOutside.listening);
    expect(connection.sent.last, {'t': 'mute', 'muted': false});
    audio.mic.add(Uint8List(640));
    expect(connection.sound, hasLength(1));
    connection.voiceIn.add((turn: 3, pcm: Uint8List(4800)));
    expect(audio.played[3], 4800);
    await it.end();
  });

  test('once a recording stops, the call is as the person\'s Mute and what '
      'plays leave it', () async {
    final it = talk();
    await it.start();
    it
      ..mute(true)
      ..giveWay(true)
      ..giveWay(false);
    expect(it.silent, isTrue);
    expect(connection.kinds.where((kind) => kind == 'mute'), hasLength(1));
    it
      ..mute(false)
      ..giveWay(true)
      ..holdOff(true)
      ..giveWay(false);
    expect(it.heldOff, isTrue);
    expect(connection.sent.last, {'t': 'mute', 'muted': true});
    it.holdOff(false);
    expect(connection.sent.last, {'t': 'mute', 'muted': false});
    await it.end();
  });

  test('a limit still ends the call while the app records, with no tone into '
      'the recording', () async {
    for (final recording in [true, false]) {
      connection = FakeConnection();
      audio = FakeAudio();
      final it = talk();
      await it.start();
      connection.say({'t': 'ready', 'usage': usage});
      it.giveWay(recording);
      connection.say({'t': 'end', 'reason': 'quiet', 'usage': usage});
      expect(it.stopped, TalkStop.quiet);
      expect(audio.closed, isTrue);
      expect(audio.closingTone, recording ? isNull : isNotNull);
    }
  });

  test('a talk the server ends while the phone has the sound for a call asks '
      'nothing of the speaker, not even the tone', () async {
    final it = talk();
    await it.start();
    connection.say({'t': 'ready', 'usage': usage});
    connection.say({'t': 'say', 'turn': 1, 'text': 'Hello there.'});
    connection.say({'t': 'state', 'state': 'speaking'});
    connection.voiceIn.add((turn: 1, pcm: Uint8List(48000 * 3)));
    await pumpEventQueue();
    expect(audio.played, isNotEmpty);
    audio.pressed.add(TalkPress.call);
    final played = audio.played.length;
    connection.voiceIn.add((turn: 1, pcm: Uint8List(48000)));
    await Future<void>.delayed(const Duration(milliseconds: 200));
    connection.say({'t': 'end', 'reason': 'quiet', 'usage': usage});
    await pumpEventQueue();
    expect(it.stopped, TalkStop.quiet);
    expect(audio.played, hasLength(played));
    expect(audio.closed, isTrue);
    expect(audio.closingTone, isNull);
  });

  test(
    'Hidden Notes closing tells the server once, and the next context has no hidden note',
    () async {
      host.hiddenOpen = true;
      final it = talk();
      await it.start();
      final started = connection.sent.first['context']! as Map;
      expect(
        (started['notes']! as List).any((note) => note['hidden'] == true),
        isTrue,
      );

      host.hiddenOpen = false;
      it.hiddenClosed();

      expect(
        [
          for (final message in connection.sent)
            if (message['t'] == 'scope') message,
        ],
        [
          {'t': 'scope', 'hidden': false},
        ],
      );
      final sent = connection.sent.last;
      expect(sent['t'], 'context');
      final notes = (sent['context']! as Map)['notes']! as List;
      expect(notes.any((note) => note['hidden'] == true), isFalse);
      expect(notes.any((note) => note['title'] == 'Private'), isFalse);
    },
  );

  test('every refusal before the socket opens says why', () async {
    for (final (refused, why) in [
      (const TalkTimeUsedUp(null), TalkStop.usedUp),
      (const TalkElsewhere(), TalkStop.elsewhere),
      (const TalkSignedOut(), TalkStop.signedOut),
      (const TalkProNeeded(), TalkStop.proNeeded),
      (const TalkNotOffered(), TalkStop.notOffered),
      (const TalkNotNow(), TalkStop.notNow),
      (const TalkOffline(), TalkStop.offline),
    ]) {
      final it = talk(connect: () async => throw refused);
      await it.start();
      expect(it.stopped, why);
      expect(it.phase, TalkPhase.ended);
    }
  });

  test(
    'a microphone not allowed never opens the socket, and one that will not open ends the talk',
    () async {
      audio.allow = false;
      var opened = false;
      final denied = talk(
        connect: () async {
          opened = true;
          return connection;
        },
      );
      await denied.start();
      expect(denied.stopped, TalkStop.microphoneDenied);
      expect(opened, isFalse);

      // The sound opens before the socket, so a microphone that won't open
      // never opens one either.
      audio
        ..allow = true
        ..noMicrophone = true;
      final none = talk(
        connect: () async {
          opened = true;
          return connection;
        },
      );
      await none.start();
      expect(none.stopped, TalkStop.noMicrophone);
      expect(opened, isFalse);
    },
  );

  test(
    'the microphone stream ending ends the talk, so a device that will not reopen is said',
    () async {
      final it = talk();
      await it.start();
      connection.say({'t': 'ready', 'usage': usage});
      expect(it.phase, TalkPhase.listening);
      await audio.mic.close();
      expect(it.stopped, TalkStop.noMicrophone);
      expect(it.phase, TalkPhase.ended);
    },
  );

  test('the sound starts before the socket is opened, so a phone locked '
      'the moment Call is pressed keeps the talk awake', () async {
    final waiting = Completer<TalkConnection>();
    final it = talk(connect: () => waiting.future);
    unawaited(it.start());
    await pumpEventQueue();
    expect(audio.mic.hasListener, isTrue);
    expect(it.phase, TalkPhase.opening);
    // A call or Mute pressed while it opens is told to the server with start.
    it.mute(true);
    waiting.complete(connection);
    await pumpEventQueue();
    expect(connection.kinds.take(2), ['start', 'mute']);
    await it.end();
  });

  test('a call that takes the sound while the talk opens is told to the '
      'server with start', () async {
    final waiting = Completer<TalkConnection>();
    final it = talk(connect: () => waiting.future);
    unawaited(it.start());
    await pumpEventQueue();
    audio.pressed.add(TalkPress.call);
    expect(it.pausedForCall, isTrue);
    waiting.complete(connection);
    await pumpEventQueue();
    expect(connection.kinds.take(2), ['start', 'pause']);
    await it.end();
  });

  test(
    'the server ending it, the socket dropping, and ending it here',
    () async {
      final used = talk();
      await used.start();
      connection.say({
        't': 'end',
        'reason': 'used-up',
        'usage': {...usage, 'creditSeconds': 0},
      });
      expect(used.stopped, TalkStop.usedUp);
      expect(used.usage!.secondsLeft, 0);
      expect(audio.closed, isTrue);

      connection = FakeConnection();
      final dropped = talk();
      await dropped.start();
      await connection.server.close();
      expect(dropped.stopped, TalkStop.lost);

      connection = FakeConnection();
      final ended = talk();
      await ended.start();
      await ended.end();
      expect(connection.sent.last, {'t': 'end'});
      expect(ended.stopped, TalkStop.ended);
      expect(connection.closed, isTrue);
    },
  );

  test(
    'a turn Kapy could not answer is marked, and the talk carries on',
    () async {
      final it = talk();
      await it.start();
      connection.say({'t': 'final', 'turn': 3, 'text': 'Hmm?'});
      connection.say({'t': 'failed', 'turn': 3});
      expect(it.lines.last.failed, isTrue);
      expect(it.stopped, isNull);
    },
  );

  test(
    'messages read as the contract has them, and unknown ones are passed over',
    () {
      expect(TalkMessage.fromJson({'t': 'something-new'}), isNull);
      expect(
        TalkMessage.fromJson({'t': 'say', 'turn': 'x', 'text': 'a'}),
        isNull,
      );
      final ended =
          TalkMessage.fromJson({'t': 'end', 'reason': 'who-knows'})!
              as TalkEnded;
      expect(ended.reason, TalkEnd.failed);
      final trial = TalkUsage.fromJson({
        ...usage,
        'usedSeconds': 240,
        'quotaSeconds': 600,
        'creditSeconds': 0,
        'proSeconds': 10800,
        'period': 'trial',
      })!;
      expect(trial.period, TalkPeriod.trial);
      expect(trial.secondsLeft, 360);
      expect(trial.proSeconds, 10800);
      // The balance: no date, and what Pro brings for a trial's words.
      final balance = TalkUsage.fromJson(usage)!;
      expect(balance.period, TalkPeriod.balance);
      expect(balance.secondsLeft, 1740);
      expect(balance.includedLeft, 0);
      expect(
        TalkUsage.fromJson({...usage, 'proSeconds': 5400})!.proSeconds,
        5400,
      );
      expect(
        TalkUsage.fromJson({...usage}..remove('proSeconds'))!.proSeconds,
        0,
      );
      expect(TalkUsage.fromJson({...usage, 'proSeconds': -5})!.proSeconds, 0);
      // An answer from before the balance, with a date and a month.
      final old = TalkUsage.fromJson({
        'usedSeconds': 60,
        'quotaSeconds': 1800,
        'creditSeconds': 0,
        'resetsAt': '2027-01-01T00:00:00.000Z',
        'period': 'month',
      })!;
      expect(old.period, TalkPeriod.balance);
      expect(old.secondsLeft, 1740);
      expect(TalkUsage.fromJson({...usage}..remove('usedSeconds')), isNull);
      final audio = talkAudioOf(Uint8List.fromList([7, 0, 0, 0, 1, 2]))!;
      expect(audio.turn, 7);
      expect(audio.pcm, [1, 2]);
      expect(talkAudioOf(Uint8List(3)), isNull);
    },
  );

  test('what was heard of a cut answer trails off once', () {
    expect(
      trailedOff('You told Arjun the pricing'),
      'You told Arjun the pricing…',
    );
    expect(
      trailedOff('and to ask Ana which palace to skip. '),
      'and to ask Ana which palace to skip…',
    );
    expect(trailedOff('four nights in Alfama,'), 'four nights in Alfama…');
    expect(trailedOff('Is that right? '), 'Is that right?');
  });

  test('outside the app the talk shows its state and time, never its words, '
      'and Mute and End there work', () async {
    final it = talk();
    await it.start();
    // From the moment the sound starts, as the call's own screen says it,
    // with no time counted yet and nothing sent.
    expect(audio.outside, [TalkOutside.starting]);
    expect(it.phase, TalkPhase.opening);
    expect(it.began, isNull);
    expect(connection.sound, isEmpty);
    connection.say({'t': 'ready', 'usage': usage});
    expect(audio.outside, [TalkOutside.starting, TalkOutside.listening]);
    expect(audio.shownSince, it.began);
    connection
      ..say({'t': 'final', 'turn': 1, 'text': 'What did I promise Arjun?'})
      ..say({'t': 'state', 'state': 'thinking'})
      ..say({'t': 'say', 'turn': 1, 'text': 'The pricing page.'})
      ..say({'t': 'state', 'state': 'speaking'})
      ..say({'t': 'state', 'state': 'listening'});
    expect(audio.outside, [
      TalkOutside.starting,
      TalkOutside.listening,
      TalkOutside.thinking,
      TalkOutside.speaking,
      TalkOutside.listening,
    ]);

    audio.pressed.add(TalkPress.mute);
    expect(it.muted, isTrue);
    expect(connection.sent.last, {'t': 'mute', 'muted': true});
    expect(audio.outside.last, TalkOutside.muted);
    audio.pressed.add(TalkPress.unmute);
    expect(it.muted, isFalse);
    expect(audio.outside.last, TalkOutside.listening);

    audio.pressed.add(TalkPress.end);
    await pumpEventQueue();
    expect(it.stopped, TalkStop.ended);
    expect(connection.sent.last, {'t': 'end'});
    expect(audio.outside.last, isNull);
  });

  test('a talk that never got going shows nothing outside the app', () async {
    audio.allow = false;
    final it = talk();
    await it.start();
    expect(it.stopped, TalkStop.microphoneDenied);
    expect(audio.outside, isEmpty);
  });

  test('the sound is shown outside the app before the socket opens, and '
      'taken away when the talk is refused', () async {
    final opening = Completer<TalkConnection>();
    final it = talk(connect: () => opening.future);
    final started = it.start();
    await pumpEventQueue();
    expect(audio.outside, [TalkOutside.starting]);
    opening.completeError(const TalkOffline());
    await started;
    expect(it.stopped, TalkStop.offline);
    expect(audio.outside, [TalkOutside.starting, null]);
  });

  test('cut in on once whole, the answer kept keeps only what was heard, and '
      'nothing is made again', () async {
    final it = talk();
    await it.start();
    connection
      ..say({'t': 'ready', 'usage': usage})
      ..say({'t': 'final', 'turn': 1, 'text': 'Add eggs.'})
      ..say({'t': 'say', 'turn': 1, 'text': 'Done, I added eggs.'})
      ..say({
        't': 'done',
        'turn': 1,
        'reply': 'Done, I added eggs. That is the whole list.',
        'changes': [],
        'newNote': null,
        'actions': [
          {'do': 'add_task', 'input': '{"note":"Groceries","text":"eggs"}'},
        ],
        'cut': false,
      });
    await pumpEventQueue();
    expect(host.answers, hasLength(1));
    connection.say({'t': 'stop', 'turn': 1});
    expect(audio.stopped, [1]);
    connection.say({
      't': 'done',
      'turn': 1,
      'reply': 'Done, I added eggs. That is',
      'changes': [],
      'newNote': null,
      'actions': [],
      'cut': true,
    });
    await pumpEventQueue();
    expect(host.answers, hasLength(1));
    expect(host.heard, [('answer-1', 'Done, I added eggs. That is')]);
    expect(it.lines.last.cut, isTrue);
    expect(it.lines.last.text, 'Done, I added eggs. That is');
  });

  group('a call that carries on', () {
    const talkId = '0b7f5f2e-6a43-4d2c-9a3e-6f0d2c1a9b11';

    /// [ms] of a voice: a pitch at 140 Hz with its overtones, loud.
    Uint8List voice(int ms) {
      final samples = Int16List(ms * 16);
      for (var i = 0; i < samples.length; i++) {
        var v = 0.0;
        for (var k = 1; k <= 6; k++) {
          v += math.sin(2 * math.pi * 140 * k * i / 16000) / k;
        }
        samples[i] = (v * 5000 * (1 + 0.3 * math.sin(i / 230))).round();
      }
      return samples.buffer.asUint8List();
    }

    /// [ms] of a noise as loud as a voice: a cough, a door, a clap.
    Uint8List noise(int ms, {int seed = 1}) {
      final random = math.Random(seed);
      final samples = Int16List(ms * 16);
      for (var i = 0; i < samples.length; i++) {
        samples[i] = ((random.nextDouble() * 2 - 1) * 9000).round();
      }
      return samples.buffer.asUint8List();
    }

    /// [pcm] into the microphone, 20 ms at a time.
    void hear(Uint8List pcm) {
      for (var at = 0; at < pcm.length; at += 640) {
        audio.mic.add(
          Uint8List.sublistView(pcm, at, math.min(at + 640, pcm.length)),
        );
      }
    }

    test(
      'the call meter follows speech and playback and goes quiet on a stall',
      () {
        fakeAsync((async) {
          final it = talk();
          unawaited(it.start());
          async.flushMicrotasks();
          connection.say({'t': 'ready', 'usage': usage});
          expect(it.voiceLevel.level, 0);
          hear(sound(120));
          hear(voice(200));
          expect(it.voiceLevel.kapy, isFalse);
          expect(it.voiceLevel.level, greaterThan(0));
          async.elapse(const Duration(milliseconds: 200));
          expect(it.voiceLevel.level, 0);
          it.mute(true);
          hear(voice(200));
          expect(it.voiceLevel.level, 0);
          connection.voiceIn.add((turn: 1, pcm: sound(300, -12)));
          async.elapse(const Duration(milliseconds: 50));
          expect(it.voiceLevel.kapy, isTrue);
          expect(it.voiceLevel.level, greaterThan(0));
          async.elapse(const Duration(milliseconds: 400));
          expect(it.voiceLevel.level, 0);
          unawaited(it.end());
          async.flushMicrotasks();
        });
      },
    );

    Future<KapyTalk> paused() async {
      final it = talk();
      await it.start();
      connection.say({'t': 'ready', 'usage': usage, 'talk': talkId, 'n': 1});
      connection.say({'t': 'state', 'state': 'paused', 'n': 2});
      return it;
    }

    test('paused after a quiet spell, the phone sends nothing; when the person '
        'speaks it carries on, the words that began it first', () async {
      final it = await paused();
      final sent = connection.sound.length;
      hear(Uint8List(2 * 16000 * 2));
      expect(connection.sound, hasLength(sent));
      expect(connection.kinds, isNot(contains('resume')));
      final speech = voice(1500);
      for (var at = 0; !connection.kinds.contains('resume'); at += 640) {
        audio.mic.add(Uint8List.sublistView(speech, at, at + 640));
      }
      // What came before the voice kept, then the voice, all from after the
      // pause began: a second and a half, plus the 300 ms sent at once when
      // the voice is found (that burst is taken back out of the next silence).
      final kept = connection.sound
          .skip(sent)
          .fold<int>(0, (n, f) => n + f.length);
      expect(kept, inInclusiveRange(56320, 57600));
      // From here on, sound goes as it comes.
      final after = connection.sound.length;
      audio.mic.add(Uint8List(640));
      expect(connection.sound, hasLength(after + 1));
      connection.say({'t': 'state', 'state': 'listening', 'n': 3});
      expect(it.phase, TalkPhase.listening);
      await it.end();
    });

    test('a cough, a door or a clap doesn\'t carry it on', () async {
      final it = await paused();
      hear(Uint8List(8000 * 2));
      for (var seed = 1; seed <= 20; seed++) {
        hear(noise(250, seed: seed));
        hear(Uint8List(3000 * 2));
      }
      expect(connection.kinds, isNot(contains('resume')));
      expect(it.phase, TalkPhase.paused);
      await it.end();
    });

    test('muted, or paused for a call, speech neither carries it on nor is '
        'kept for when it does', () async {
      final it = await paused();
      it.mute(true);
      hear(voice(1500));
      expect(connection.kinds, isNot(contains('resume')));
      it.mute(false);
      hear(Uint8List(2000 * 2));
      final sent = connection.sound.length;
      hear(voice(500));
      expect(connection.kinds.last, 'resume');
      // What was kept holds only sound from after unmuting: silence, then
      // the voice; none of the voice said while muted.
      final kept = connection.sound.skip(sent).toList();
      final loudFrames = kept.where((f) => f.any((b) => b != 0)).length;
      expect(loudFrames, lessThanOrEqualTo(25));
      await it.end();

      connection = FakeConnection();
      final call = await paused();
      call.pauseForCall();
      final before = connection.sound.length;
      hear(voice(1500));
      expect(connection.sound, hasLength(before));
      expect(connection.kinds.where((kind) => kind == 'resume'), isEmpty);
      await call.end();
    });

    test('a lost connection keeps the talk and rejoins it over a new one, '
        'saying what it got', () async {
      final again = FakeConnection();
      var opened = 0;
      final it = talk(connect: () async => opened++ == 0 ? connection : again);
      await it.start();
      connection.say({'t': 'ready', 'usage': usage, 'talk': talkId, 'n': 1});
      connection.say({'t': 'state', 'state': 'speaking', 'n': 2});
      connection.say({'t': 'say', 'turn': 1, 'text': 'Hello.', 'n': 3});
      connection.voiceIn.add((turn: 1, pcm: Uint8List(4800)));
      connection.voiceIn.add((turn: 1, pcm: Uint8List(2400)));
      connection.drop();
      await pumpEventQueue();
      expect(it.stopped, isNull);
      expect(again.sent.first, {
        't': 'rejoin',
        'talk': talkId,
        'n': 3,
        'heard': {'turn': 1, 'bytes': 7200},
      });
      expect(it.reconnecting, isFalse);
      expect(it.lines.single.text, 'Hello.');
      expect(audio.outside, contains(TalkOutside.reconnecting));
      // Sound goes over the new socket.
      audio.mic.add(Uint8List(640));
      expect(again.sound, hasLength(1));
      await it.end();
    });

    test(
      'Hidden Notes closing while the talk rejoins is said once, right after '
      'rejoin, and not if the talk is over',
      () async {
        host.hiddenOpen = true;
        final later = [FakeConnection(), FakeConnection()];
        final gates = [
          Completer<TalkConnection>(),
          Completer<TalkConnection>(),
        ];
        var opened = 0;
        final it = talk(
          connect: () {
            final n = opened++;
            if (n == 0) return Future.value(connection);
            return gates[n - 1].future;
          },
        );
        await it.start();
        connection.say({'t': 'ready', 'usage': usage, 'talk': talkId, 'n': 1});
        connection.drop();
        await pumpEventQueue();
        expect(it.reconnecting, isTrue);

        host.hiddenOpen = false;
        it.hiddenClosed();
        it.hiddenClosed();
        expect(later[0].sent, isEmpty);

        gates[0].complete(later[0]);
        await pumpEventQueue();
        expect(later[0].sent.take(4).toList(), [
          {'t': 'rejoin', 'talk': talkId, 'n': 1, 'heard': null},
          {'t': 'scope', 'hidden': false},
          {'t': 'context', 'context': host.context('')},
          {'t': 'mute', 'muted': false},
        ]);
        final notes = (later[0].sent[2]['context']! as Map)['notes']! as List;
        expect(notes.any((note) => note['hidden'] == true), isFalse);
        expect(notes.any((note) => note['title'] == 'Private'), isFalse);
        expect(later[0].kinds.where((kind) => kind == 'scope'), hasLength(1));

        later[0].drop();
        await pumpEventQueue();
        gates[1].complete(later[1]);
        await pumpEventQueue();
        expect(later[1].sent.first['t'], 'rejoin');
        expect(later[1].sent[1]['t'], 'mute');
        expect(later[1].kinds, isNot(contains('scope')));
        await it.end();

        connection = FakeConnection();
        final ender = FakeConnection();
        final held = Completer<TalkConnection>();
        var calls = 0;
        var ending = false;
        final over = talk(
          connect: () async {
            if (calls++ == 0) return connection;
            if (ending) return ender;
            return held.future;
          },
        );
        await over.start();
        connection.say({'t': 'ready', 'usage': usage, 'talk': talkId, 'n': 1});
        connection.drop();
        await pumpEventQueue();
        over.hiddenClosed();
        ending = true;
        await over.end();
        await pumpEventQueue();
        expect(ender.kinds, ['rejoin', 'end']);
        final late = FakeConnection();
        held.complete(late);
        await pumpEventQueue();
        expect(late.kinds, isNot(contains('scope')));
        over.hiddenClosed();
        expect(late.kinds, isNot(contains('scope')));
      },
    );

    test('unmuted while it rejoins, the talk tells the server once it has, '
        'so what is said is heard again', () async {
      final again = FakeConnection();
      final rejoining = Completer<TalkConnection>();
      var opened = 0;
      final it = talk(
        connect: () =>
            opened++ == 0 ? Future.value(connection) : rejoining.future,
      );
      await it.start();
      connection.say({'t': 'ready', 'usage': usage, 'talk': talkId, 'n': 1});
      it.mute(true);
      expect(connection.sent.last, {'t': 'mute', 'muted': true});
      connection.drop();
      await pumpEventQueue();
      expect(it.reconnecting, isTrue);
      it.mute(false);
      rejoining.complete(again);
      await pumpEventQueue();
      expect(it.reconnecting, isFalse);
      expect(again.sent.first['t'], 'rejoin');
      // The server kept the talk muted: told nothing, it drops every frame.
      expect(again.sent, contains(equals({'t': 'mute', 'muted': false})));
      audio.mic.add(Uint8List(640));
      expect(again.sound, hasLength(1));
      await it.end();
    });

    test('silence from the server for five seconds, or another network, '
        'rejoins at once', () {
      fakeAsync((async) {
        final sockets = [
          connection,
          FakeConnection(),
          FakeConnection(),
          FakeConnection(),
        ];
        var opened = 0;
        final it = talk(connect: () async => sockets[opened++]);
        final networks = StreamController<void>.broadcast(sync: true);
        final withNetwork = KapyTalk(
          connect: () async => sockets[opened++],
          audio: FakeAudio(),
          host: host,
          networkChanges: networks.stream,
        );
        unawaited(it.start());
        async.flushMicrotasks();
        connection.say({'t': 'ready', 'usage': usage, 'talk': talkId, 'n': 1});
        async.elapse(const Duration(milliseconds: 4900));
        expect(opened, 1);
        async.elapse(const Duration(milliseconds: 600));
        expect(opened, 2);
        expect(sockets[1].sent.first['t'], 'rejoin');
        unawaited(it.end());

        unawaited(withNetwork.start());
        async.flushMicrotasks();
        sockets[2].say({'t': 'ready', 'usage': usage, 'talk': talkId, 'n': 1});
        expect(opened, 3);
        networks.add(null);
        async.flushMicrotasks();
        expect(opened, 4);
        expect(sockets[3].sent.first['t'], 'rejoin');
        unawaited(withNetwork.end());
        async.flushMicrotasks();
      });
    });

    test('a talk that can\'t be rejoined within a minute ends, and a call '
        'that ends by itself says so with a tone', () {
      fakeAsync((async) {
        var opened = 0;
        final it = talk(
          connect: () async {
            if (opened++ == 0) return connection;
            throw const TalkOffline();
          },
        );
        unawaited(it.start());
        async.flushMicrotasks();
        connection.say({'t': 'ready', 'usage': usage, 'talk': talkId, 'n': 1});
        connection.drop();
        async.elapse(const Duration(seconds: 59));
        expect(it.stopped, isNull);
        expect(it.reconnecting, isTrue);
        async.elapse(const Duration(seconds: 5));
        expect(it.stopped, TalkStop.lost);
        expect(audio.closingTone, isNotNull);
      });
    });

    test('ten quiet minutes end it with the tone; the person ending it hears '
        'none', () async {
      final it = await paused();
      connection.say({'t': 'end', 'reason': 'quiet', 'n': 3});
      expect(it.stopped, TalkStop.quiet);
      expect(audio.closingTone, isNotNull);

      connection = FakeConnection();
      audio = FakeAudio();
      final ended = talk();
      await ended.start();
      connection.say({'t': 'ready', 'usage': usage, 'talk': talkId, 'n': 1});
      await ended.end();
      expect(audio.closed, isTrue);
      expect(audio.closingTone, isNull);
    });

    test('after a phone call, the phone giving the sound back, or the app '
        'coming back, carries on with no tap', () async {
      final it = talk();
      await it.start();
      connection.say({'t': 'ready', 'usage': usage, 'talk': talkId, 'n': 1});
      audio.pressed.add(TalkPress.call);
      expect(it.pausedForCall, isTrue);
      audio.pressed.add(TalkPress.carryOn);
      await pumpEventQueue();
      expect(it.pausedForCall, isFalse);
      expect(connection.sent.last, {'t': 'resume'});
      connection.say({'t': 'state', 'state': 'listening', 'n': 2});

      audio.pressed.add(TalkPress.call);
      expect(it.pausedForCall, isTrue);
      it.cameBack();
      await pumpEventQueue();
      expect(it.pausedForCall, isFalse);
      await it.end();
    });

    test(
      'a microphone gone silent for two seconds has its sound started '
      'again, paused after a quiet spell too, but never muted or in a call',
      () {
        fakeAsync((async) {
          final it = talk();
          unawaited(it.start());
          async.flushMicrotasks();
          connection.say({
            't': 'ready',
            'usage': usage,
            'talk': talkId,
            'n': 1,
          });
          async.elapse(const Duration(milliseconds: 2500));
          expect(audio.carriedOn, 1);
          connection.say({'t': 'state', 'state': 'paused', 'n': 2});
          async.elapse(const Duration(seconds: 1));
          audio.mic.add(Uint8List(640));
          async.elapse(const Duration(milliseconds: 2500));
          expect(audio.carriedOn, 2);
          it.mute(true);
          async.elapse(const Duration(seconds: 5));
          expect(audio.carriedOn, 2);
          it.mute(false);
          it.pauseForCall();
          async.elapse(const Duration(seconds: 5));
          expect(audio.carriedOn, 2);
          unawaited(it.end());
          async.flushMicrotasks();
        });
      },
    );

    test('ending while reconnecting still tells the server, over a socket '
        'of its own', () async {
      final ender = FakeConnection();
      var calls = 0;
      var ending = false;
      final it = talk(
        connect: () async {
          if (calls++ == 0) return connection;
          if (ending) return ender;
          throw const TalkOffline();
        },
      );
      await it.start();
      connection.say({'t': 'ready', 'usage': usage, 'talk': talkId, 'n': 1});
      connection.drop();
      await pumpEventQueue();
      expect(it.reconnecting, isTrue);
      ending = true;
      await it.end();
      await pumpEventQueue();
      expect(ender.kinds, ['rejoin', 'end']);
      expect(ender.closed, isTrue);
    });

    test('an aside is Kapy\'s voice only: no line of the talk', () async {
      final it = talk();
      await it.start();
      connection.say({'t': 'ready', 'usage': usage, 'talk': talkId, 'n': 1});
      connection.say({
        't': 'aside',
        'turn': 4,
        'text': 'One more minute, then this talk ends.',
        'n': 2,
      });
      connection.voiceIn.add((turn: 4, pcm: Uint8List(4800)));
      expect(it.lines, isEmpty);
      expect(audio.played[4], 4800);
      await it.end();
    });
  });
}
