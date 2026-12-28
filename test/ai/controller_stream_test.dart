import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kapy_notes/ai/answer_engine.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/ai/kapy_ai_controller.dart';
import 'package:kapy_notes/core/platform.dart';
import 'package:kapy_notes/sync/key_store.dart';

import '../support/haptics.dart';
import 'ai_fakes.dart';

void main() {
  late FakeDeviceModel device;
  late StreamController<String> writing;
  late int notified;

  setUp(() {
    device = FakeDeviceModel();
    writing = StreamController<String>();
    device.writing = writing;
    notified = 0;
  });

  Future<KapyAiController> build() async {
    final store = MemoryStore();
    final ai = KapyAiController(
      store: store,
      notes: await notesWith([
        noteJson('lisbon', 'Lisbon trip\nflights'),
      ], store: store),
      device: device,
      token: () => null,
      client: MockClient((_) async => http.Response(jsonEncode({}), 404)),
      secrets: InMemorySecureStore(),
      codex: FakeLocalTool(KapyAccountKind.codex),
      claudeCode: FakeLocalTool(KapyAccountKind.claudeCode),
      apiBaseUrl: Uri.parse('https://api.test/'),
      now: () => testNow,
    );
    ai.addListener(() => notified++);
    addTearDown(ai.dispose);
    return ai;
  }

  test('the answer shows as it is written, then is kept whole', () async {
    final ai = await build();
    final asking = ai.ask('Lisbon?');
    await settle();
    final chatId = ai.current!.id;
    expect(ai.answering, isTrue);
    expect(ai.streamed, (chatId: chatId, text: ''));
    writing.add('  Flights are');
    await settle();
    await Future<void>.delayed(const Duration(milliseconds: 40));
    expect(ai.streamed?.text, 'Flights are');
    writing.add(' **€620**.');
    await writing.close();
    await asking;
    expect(ai.streamed, isNull);
    expect(ai.answering, isFalse);
    final answer = ai.current!.messages.last;
    expect(answer.role, KapyRole.assistant);
    expect(answer.text, 'Flights are **€620**.');
    expect(answer.end, isNull);
    expect(answer.read.single.noteId, 'lisbon');
  });

  test("the answer's first words are felt once, as a light tap", () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    AppPlatform.debugTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => AppPlatform.debugTargetPlatformOverride = null);
    final felt = listenForHaptics();
    final ai = await build();
    final asking = ai.ask('Lisbon?');
    await settle();
    writing.add('  ');
    await settle();
    expect(felt, isEmpty, reason: 'nothing written yet');
    writing.add('Flights are');
    await settle();
    expect(felt, [Felt.light]);
    writing.add(' **€620**.');
    await writing.close();
    await asking;
    expect(felt, [Felt.light]);
  });

  test(
    'pieces that come fast are told to the panel a frame at a time',
    () async {
      final ai = await build();
      final asking = ai.ask('Lisbon?');
      await settle();
      final before = notified;
      for (var i = 0; i < 100; i++) {
        writing.add('word ');
      }
      await settle();
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(notified - before, lessThan(5));
      await writing.close();
      await asking;
    },
  );

  test('Stop keeps what is written and stops the model', () async {
    final ai = await build();
    final asking = ai.ask('Lisbon?');
    await settle();
    writing.add('Flights are');
    await settle();
    ai.stopAnswer();
    await asking;
    expect(device.stopped, isTrue);
    expect(ai.pending, isNull);
    expect(ai.answering, isFalse);
    final answer = ai.current!.messages.last;
    expect(answer.text, 'Flights are');
    expect(answer.end, KapyEnd.stopped);
  });

  test(
    'Stop before a word keeps nothing and says nothing went wrong',
    () async {
      final ai = await build();
      final asking = ai.ask('Lisbon?');
      await settle();
      ai.stopAnswer();
      await asking;
      expect(device.stopped, isTrue);
      expect(ai.pending, isNull);
      expect(ai.current!.messages.single.role, KapyRole.user);
    },
  );

  test(
    'a failure partway keeps the words, cut off, and offers Try again',
    () async {
      final ai = await build();
      final asking = ai.ask('Lisbon?');
      await settle();
      writing
        ..add('Flights are')
        ..addError(const AnswerFailed('The connection dropped.'));
      await asking;
      final cut = ai.current!.messages.last;
      expect(cut.text, 'Flights are');
      expect(cut.end, KapyEnd.cut);
      final failed = ai.pending! as KapyFailed;
      expect(failed.message, 'The connection dropped.');
      expect(failed.retry, isTrue);

      // Try again answers the same question after the cut one, which stays:
      // a message is never taken back from the other devices.
      writing = StreamController<String>();
      device.writing = writing;
      final retrying = ai.proceed();
      await settle();
      writing.add('Flights are €620.');
      await writing.close();
      await retrying;
      final messages = ai.current!.messages;
      expect(messages.map((m) => m.role), [
        KapyRole.user,
        KapyRole.assistant,
        KapyRole.assistant,
      ]);
      expect(messages.last.text, 'Flights are €620.');
      expect(messages.last.end, isNull);
      expect(device.asked.last.question, 'Lisbon?');
      expect(device.asked.last.history, isEmpty);
    },
  );

  test('a failure before any words fails the question as before', () async {
    final ai = await build();
    final asking = ai.ask('Lisbon?');
    await settle();
    writing.addError(const AnswerFailed('Nope.'));
    await asking;
    expect(ai.current!.messages.single.role, KapyRole.user);
    expect((ai.pending! as KapyFailed).message, 'Nope.');
  });
}
