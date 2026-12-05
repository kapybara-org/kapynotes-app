import 'dart:convert';

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/answer_engine.dart';
import 'package:kapy_notes/ai/tool_helper.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel(MacToolHelper.channelName);
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  const request = HelperRequest(
    tool: 'claude',
    arguments: ['--print', '--model', 'sonnet'],
    stdin: 'the notes',
    timeout: Duration(seconds: 120),
    maxOutput: 65536,
    expectedVersion: '2.1.326 (Claude Code)',
  );

  test('available only when the helper answers the ping', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'ping');
      return {'pong': true, 'streams': true};
    });
    final helper = MacToolHelper();
    expect(helper.streams, isFalse);
    expect(await helper.available(), isTrue);
    expect(helper.streams, isTrue);

    messenger.setMockMethodCallHandler(
      channel,
      (_) async => {'pong': true, 'streams': false},
    );
    expect(await helper.available(), isTrue);
    expect(helper.streams, isFalse, reason: 'a helper that does not say so');

    messenger.setMockMethodCallHandler(
      channel,
      (_) async => {'pong': false, 'streams': false},
    );
    expect(await MacToolHelper().available(), isFalse);

    messenger.setMockMethodCallHandler(
      channel,
      (_) async => throw PlatformException(code: 'unavailable'),
    );
    expect(await MacToolHelper().available(), isFalse);

    messenger.setMockMethodCallHandler(channel, null);
    expect(await MacToolHelper().available(), isFalse);
  });

  test('a run goes as one JSON request and comes back read', () async {
    Object? sent;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'run');
      sent = jsonDecode(call.arguments as String);
      return '{"outcome":"ran","exitCode":0,"stdout":"the answer"}';
    });
    final result = await MacToolHelper().run(request);
    expect(result.outcome, HelperOutcome.ran);
    expect(result.exitCode, 0);
    expect(result.stdout, 'the answer');
    expect(sent, {
      'tool': 'claude',
      'arguments': ['--print', '--model', 'sonnet'],
      'stdin': 'the notes',
      'timeoutMs': 120000,
      'maxOutput': 65536,
      'freshHome': false,
      'expectedVersion': '2.1.326 (Claude Code)',
      'runId': null,
      'stream': false,
    });
  });

  /// The client calling back with a chunk of a run's output, as
  /// ToolRunnerClient does for each chunk message from the helper.
  Future<void> output(String runId, String text) async {
    await messenger.handlePlatformMessage(
      MacToolHelper.channelName,
      const StandardMethodCodec().encodeMethodCall(
        MethodCall('output', {
          'runId': runId,
          'chunk': Uint8List.fromList(utf8.encode(text)),
        }),
      ),
      (_) {},
    );
  }

  test('a streamed run hands its own output on as it comes, in order, '
      'and nothing after it ends', () async {
    const streamed = HelperRequest(
      tool: 'claude',
      arguments: ['--print'],
      timeout: Duration(seconds: 120),
      maxOutput: 4 * 1024 * 1024,
      expectedVersion: '2.1.326 (Claude Code)',
      runId: 'run-1',
      stream: true,
    );
    final helper = MacToolHelper();
    Object? sent;
    messenger.setMockMethodCallHandler(channel, (call) async {
      sent = jsonDecode(call.arguments as String);
      await output('run-1', 'one ');
      await output('run-2', 'not ours ');
      await output('run-1', 'two');
      return '{"outcome":"ran","exitCode":0,"stdout":""}';
    });
    final chunks = <String>[];
    final result = await helper.run(
      streamed,
      onOutput: (chunk) => chunks.add(utf8.decode(chunk)),
    );
    expect(chunks, ['one ', 'two']);
    expect(result.outcome, HelperOutcome.ran);
    expect(result.stdout, '');
    expect(sent, containsPair('runId', 'run-1'));
    expect(sent, containsPair('stream', true));
    await output('run-1', 'late');
    expect(chunks, ['one ', 'two']);
  });

  test('Stop asks the helper to end the run by its id', () async {
    const stoppable = HelperRequest(
      tool: 'codex',
      arguments: ['exec'],
      timeout: Duration(seconds: 120),
      maxOutput: 65536,
      expectedVersion: 'codex-cli 0.160.0',
      runId: 'run-9',
    );
    final stopped = <Object?>[];
    final killed = Completer<void>();
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'stop':
          stopped.add(call.arguments);
          killed.complete();
          return null;
        case 'run':
          await killed.future;
          return '{"outcome":"failed","exitCode":-1,"stdout":""}';
      }
      return null;
    });
    late Future<HelperResult> running;
    final listening = answerStream((_, stop) async {
      running = MacToolHelper().run(stoppable, stop: stop);
      await running;
    }, fallback: const AnswerFailed('x')).listen((_) {});
    await pumpEventQueue();
    expect(stopped, isEmpty);
    await listening.cancel();
    expect((await running).outcome, HelperOutcome.failed);
    expect(stopped, ['run-9']);
  });

  test('every outcome name is read', () async {
    for (final outcome in HelperOutcome.values) {
      messenger.setMockMethodCallHandler(
        channel,
        (_) async => jsonEncode({'outcome': outcome.name}),
      );
      expect((await MacToolHelper().run(request)).outcome, outcome);
    }
  });

  test('anything unreadable, or no helper, is a failed run', () async {
    for (final reply in [
      'not json',
      '[]',
      '{"outcome":"ranAway"}',
      '{}',
      null,
    ]) {
      messenger.setMockMethodCallHandler(channel, (_) async => reply);
      final result = await MacToolHelper().run(request);
      expect(result.outcome, HelperOutcome.failed, reason: reply);
      expect(result.stdout, '');
    }
    messenger.setMockMethodCallHandler(
      channel,
      (_) async => throw PlatformException(code: 'unavailable'),
    );
    expect((await MacToolHelper().run(request)).outcome, HelperOutcome.failed);
    messenger.setMockMethodCallHandler(channel, null);
    expect((await MacToolHelper().run(request)).outcome, HelperOutcome.failed);
  });
}
