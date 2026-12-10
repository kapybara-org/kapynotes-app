import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kapy_notes/ai/answer_engine.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/ai/kapy_ai_controller.dart';
import 'package:kapy_notes/ai/kapy_memory.dart';
import 'package:kapy_notes/ai/memory_words.dart';
import 'package:kapy_notes/billing/billing.dart';
import 'package:kapy_notes/data/stamped.dart';
import 'package:kapy_notes/sync/key_store.dart';

import 'ai_fakes.dart';
import 'fake_cli.dart';

void main() {
  group('KapyMemories', () {
    var clock = 0;
    late MemoryStore store;
    late KapyMemories memories;

    setUp(() {
      clock = 1000;
      store = MemoryStore();
      memories = KapyMemories(
        store,
        now: () => DateTime.fromMillisecondsSinceEpoch(clock += 1000),
      );
    });

    test('keeps what it is told once, however it is written', () async {
      await memories.load();
      expect(memories.remember('Keep answers short').saved, isNotNull);
      expect(memories.remember('keep answers short.').saved, isNull);
      expect(memories.all.map((m) => m.text.v), ['Keep answers short']);
    });

    test(
      'a new name replaces the old one, which Undo can bring back',
      () async {
        await memories.load();
        final first = memories.remember('My name is Sanjay').saved!;
        final save = memories.remember('Call me Sanj');
        expect(save.replaced, [first]);
        expect(memories.all.map((m) => m.text.v), ['Call me Sanj']);
        memories
          ..forget([save.saved!.id])
          ..bringBack(save.replaced);
        expect(memories.all.map((m) => m.text.v), ['My name is Sanjay']);
      },
    );

    test('past the most it keeps, the oldest goes', () async {
      await memories.load();
      for (var i = 0; i < memoriesMax; i++) {
        memories.remember('Fact $i');
      }
      memories.remember('One more fact');
      expect(memories.all, hasLength(memoriesMax));
      expect(memories.all.first.text.v, 'One more fact');
      expect(memories.all.map((m) => m.text.v), isNot(contains('Fact 0')));
    });

    test('edits, forgets and the switch outlive a restart', () async {
      await memories.load();
      final kept = memories.remember('I live in Pune').saved!;
      final gone = memories.remember('Gunjan is my colleague').saved!;
      memories
        ..edit(kept.id, 'I live in Dehradun')
        ..forget([gone.id])
        ..on = false;
      final again = KapyMemories(store);
      expect(await again.load(), isTrue);
      expect(again.on, isFalse);
      expect(again.all.map((m) => m.text.v), ['I live in Dehradun']);
    });

    test('is on by default, and says when it held nothing yet', () async {
      expect(await memories.load(), isFalse);
      expect(memories.on, isTrue);
    });

    test('a long memory is cut to the most it keeps', () async {
      await memories.load();
      memories.remember('I prefer ${'very ' * 100}short answers');
      expect(
        memories.all.single.text.v.length,
        lessThanOrEqualTo(memoryTextMax),
      );
    });

    test('a record is taken only for its own id and kind', () {
      const memory = KapyMemory(
        id: 'a',
        text: Stamped('Keep answers short', 5),
        createdAt: 5,
        extra: {'later': 1},
      );
      final payload = memory.toPayload();
      final read = KapyMemory.fromPayload('a', payload)!;
      expect(read.text, memory.text);
      expect(read.toPayload(), payload, reason: 'later fields kept');
      expect(KapyMemory.fromPayload('b', payload), isNull);
      expect(KapyMemory.fromPayload('a', {...payload, 'kind': 'chat'}), isNull);
      expect(
        KapyMemory.fromPayload('a', {
          ...payload,
          'text': {'v': ' ', 'at': 1},
        }),
        isNull,
      );
    });
  });

  group('Kapy AI', () {
    late MemoryStore store;
    late FakeDeviceModel device;
    late List<http.Request> sent;

    setUp(() {
      store = MemoryStore();
      device = FakeDeviceModel();
      sent = [];
    });

    Future<KapyAiController> build({
      Billing? billing,
      List<Map<String, Object?>>? notes,
    }) async {
      final ai = KapyAiController(
        store: store,
        notes: await notesWith(
          notes ?? [noteJson('solar', 'Solar plan\npanels and inverter')],
          store: store,
        ),
        device: device,
        billing: billing,
        token: () => 'session-token',
        client: MockClient((request) async {
          sent.add(request);
          return http.Response(
            jsonEncode({
              'answer': 'cloud answer',
              'usage': {
                'used': 1,
                'limit': 500,
                'remaining': 499,
                'resetsAt': testNow.toUtc().toIso8601String(),
              },
            }),
            200,
          );
        }),
        secrets: InMemorySecureStore(),
        codex: FakeLocalTool(KapyAccountKind.codex),
        claudeCode: FakeLocalTool(KapyAccountKind.claudeCode),
        apiBaseUrl: Uri.parse('https://api.test/'),
        now: () => testNow,
        toolHelper: FakeToolHelper(answers: false),
      );
      addTearDown(ai.dispose);
      return ai;
    }

    String last(KapyAi ai) => ai.current!.messages.last.text;

    test('"remember that" saves it, says so, and asks no model', () async {
      final ai = await build();
      await ai.ask('Remember that Gunjan is my colleague.');
      expect(device.asked, isEmpty);
      expect(last(ai), 'Got it. I’ll remember that.');
      final question = ai.current!.messages.first;
      expect(
        ai.memoryNote(question.id)!.line,
        'Remembered: Gunjan is my colleague',
      );
      expect(ai.memories.all.single.text.v, 'Gunjan is my colleague');
    });

    test('a memory\'s own reply offers no Try again', () async {
      final ai = await build();
      await ai.ask('Remember that Gunjan is my colleague.');
      final chat = ai.current!;
      expect(ai.canTryAgain(chat, chat.messages.last), isFalse);
      await ai.tryAgain();
      expect(device.asked, isEmpty);
      expect(ai.current!.messages, hasLength(2));
    });

    test('a new chat answers with what was remembered', () async {
      final ai = await build();
      await ai.ask('Remember that Gunjan is my colleague');
      ai.newChat();
      await ai.ask('Who is Gunjan?');
      final request = device.asked.single;
      expect(request.memories, ['Gunjan is my colleague']);
      expect(request.history, isEmpty, reason: 'a new chat');
      expect(
        answerPrompt(request),
        contains('<memories>\n- Gunjan is my colleague\n</memories>'),
      );
      expect(
        instructionsFor(request),
        contains('say plainly that they told you to remember it'),
      );
    });

    test('an answer from a memory doesn’t say no note mentions it', () async {
      final ai = await build();
      await ai.ask('Remember that Gunjan is my colleague');
      await ai.ask('Who is Gunjan?');
      expect(device.asked.single.leftOut, isEmpty);
      expect(ai.current!.messages.last.leftOut, isEmpty);
    });

    test(
      'a lasting fact in a question is noticed, and the question answered',
      () async {
        final ai = await build();
        await ai.ask(
          "I'm installing a 5 kW rooftop system in Dehradun, how many panels do I need?",
        );
        final question = ai.current!.messages.first;
        expect(
          ai.memoryNote(question.id)!.line,
          "Remembered: I'm installing a 5 kW rooftop system in Dehradun",
        );
        expect(device.asked.single.memories, [
          "I'm installing a 5 kW rooftop system in Dehradun",
        ]);
        expect(last(ai), 'device answer');
      },
    );

    test('Undo takes the memory back, and the line says so', () async {
      final ai = await build();
      await ai.ask('Keep answers short');
      final question = ai.current!.messages.first;
      expect(ai.memories.all, hasLength(1));
      ai.undoMemory(question.id);
      expect(ai.memories.all, isEmpty);
      expect(ai.memoryNote(question.id)!.undone, isTrue);
      expect(ai.memoryNote(question.id)!.line, 'Not remembered');

      await ai.ask('Keep answers short');
      expect(ai.memories.all, hasLength(1));
      ai.undoMemory(question.id);
      expect(
        ai.memories.all,
        hasLength(1),
        reason: 'a second Undo on the same line takes nothing back',
      );
    });

    test('"forget" removes the memory it means, with Undo', () async {
      final ai = await build();
      await ai.ask('Remember that Gunjan is my colleague');
      await ai.ask('Remember that I live in Pune');
      ai.newChat();
      await ai.ask('Forget that Gunjan is my colleague');
      expect(device.asked, isEmpty);
      expect(last(ai), 'Done. I’ve forgotten that.');
      expect(ai.memories.all.map((m) => m.text.v), ['I live in Pune']);
      final question = ai.current!.messages.first;
      expect(
        ai.memoryNote(question.id)!.line,
        'Forgot: Gunjan is my colleague',
      );
      ai.undoMemory(question.id);
      expect(ai.memories.all, hasLength(2));
      expect(ai.memoryNote(question.id)!.line, 'Still remembered');

      await ai.ask('Forget that Gunjan is my colleague');
      expect(ai.memories.all.map((m) => m.text.v), ['I live in Pune']);
      ai.undoMemory(question.id);
      expect(ai.memories.all.map((m) => m.text.v), [
        'I live in Pune',
      ], reason: 'an undone line brings back nothing it was forgotten again');
    });

    test('"forget" with nothing like it says so', () async {
      final ai = await build();
      await ai.ask('Forget my cat');
      expect(last(ai), 'I don’t have anything like that remembered.');
      expect(device.asked, isEmpty);
    });

    test('with memory off, nothing is saved or sent', () async {
      final ai = await build();
      await ai.ask('Remember that Gunjan is my colleague');
      ai.memories.on = false;
      ai.newChat();
      await ai.ask('Remember that I live in Pune');
      expect(last(ai), startsWith('Memory is off'));
      await ai.ask('Keep answers short. Who is Gunjan?');
      expect(device.asked.single.memories, isEmpty);
      expect(ai.memories.all.map((m) => m.text.v), ['Gunjan is my colleague']);
      expect(answerPrompt(device.asked.single), isNot(contains('<memories>')));
    });

    test(
      'Kapy AI Cloud reads them as one more note, within its limits',
      () async {
        final ai = await build(
          billing: await billingOn(pro: true),
          notes: [
            for (var i = 0; i < 14; i++)
              noteJson('solar-$i', 'Solar $i\npanels ${'x' * 100}'),
          ],
        );
        await ai.ask('Remember that I prefer short answers');
        ai.newChat();
        await ai.ask('How many solar panels?');
        await ai.proceed();
        final body =
            jsonDecode(
                  sent
                      .singleWhere((r) => r.url.path.endsWith('/ai/answer'))
                      .body,
                )
                as Map;
        final notes = (body['notes'] as List).cast<Map>();
        expect(notes, hasLength(12));
        expect(notes.last['title'], memoriesTitle);
        expect(notes.last['text'], contains('- I prefer short answers'));
        expect(
          notes.fold<int>(0, (sum, n) => sum + (n['text'] as String).length),
          lessThanOrEqualTo(48000),
        );
        expect(
          ai.current!.messages.last.read.map((ref) => ref.title),
          isNot(contains(memoriesTitle)),
          reason: 'not shown as a note it read',
        );
      },
    );

    test('what goes with each answer stays within its budget', () async {
      final ai = await build();
      for (var i = 0; i < 40; i++) {
        ai.memories.remember('I prefer detail number $i ${'y' * 120}');
      }
      await ai.ask('Who am I?');
      final memories = device.asked.single.memories;
      expect(memories.length, lessThanOrEqualTo(memoryContextMax));
      expect(
        memories.fold<int>(0, (sum, m) => sum + m.length),
        lessThanOrEqualTo(memoryContextChars),
      );
    });
  });
}
