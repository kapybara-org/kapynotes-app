// One-off (KAPY-292, KAP-1009), never merged: how much longer a short
// meeting's outline takes on GitHub's Mac with the on-device checks, which
// ask the model about each decision and to-do by itself. Gemma is fetched as
// Download in Settings fetches it; each call to it is timed, and the checks
// (answers of four tokens) are summed apart from the write-up.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/answer_engine.dart';
import 'package:kapy_notes/ai/device_model.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/data/note_attachment.dart';
import 'package:kapy_notes/meetings/meeting_outline.dart';
import 'package:kapy_notes/speech/gemma_summarizer.dart';
import 'package:kapy_notes/speech/local_model_store.dart';
import 'package:kapy_notes/speech/local_models.dart';
import 'package:kapy_notes/speech/summarizer.dart';

import '../test/support/no_network.dart';
import 'offline_binding.dart';
import 'zz_kapy292_meetings.dart';

class _Timed implements AnswerEngine {
  _Timed(this.gemma);

  final GemmaSummarizer gemma;
  final calls = <({bool check, int ms})>[];

  @override
  Future<String> answer(KapyModel model, AnswerRequest request) async {
    final watch = Stopwatch()..start();
    try {
      return await gemma.answer(
        instructions: instructionsFor(request),
        prompt: answerPrompt(request),
        maxTokens: request.answerTokens,
      );
    } on SummarizerUnavailable catch (error) {
      throw AnswerFailed(error.message);
    } finally {
      calls.add((
        check: request.answerTokens == 4,
        ms: watch.elapsedMilliseconds,
      ));
    }
  }
}

/// What the test found, also kept in a file the job copies out: the
/// model's native library takes the app's output over once it loads.
final _found = File('${Directory.systemTemp.path}/kapy292-outline.txt');

void _finding(String line) {
  debugPrint('FINDING $line');
  _found.writeAsStringSync('$line\n', mode: FileMode.append, flush: true);
}

void main() {
  offlineBinding();

  test('a short meeting\'s outline, with and without its checks, on this '
      'Mac', () async {
    allowNetworkTo(['dl.kapynotes.com', 'huggingface.co', 'hf.co']);
    final temp = await Directory.systemTemp.createTemp('kapy-outline-time');
    final models = LocalModelStore(
      catalogue: const [gemma4E2bIt],
      directory: Directory('${temp.path}/models'),
    );
    await models.refresh();
    final fetch = Stopwatch()..start();
    await models.download(gemma4E2bIt);
    final state = models.stateOf(gemma4E2bIt);
    _finding(
      'model ${state.status.name} in ${fetch.elapsed.inSeconds} s'
      '${state.error == null ? '' : ': ${state.error}'}',
    );
    expect(state.status, LocalModelStatus.ready);

    final gemma = GemmaSummarizer(models: models);
    addTearDown(gemma.unload);
    _finding('readiness ${(await gemma.readiness()).name}');
    final engine = _Timed(gemma);
    final load = Stopwatch()..start();
    await engine.answer(
      PlatformDeviceModel.gemma,
      AnswerRequest(
        question: 'Say OK.',
        notes: const [],
        today: DateTime.now(),
        answerTokens: 4,
      ),
    );
    _finding('first answer, the load included: ${load.elapsedMilliseconds} ms');

    final meetings = (jsonDecode(kapy292Meetings) as Map).cast<String, Map>();
    for (final MapEntry(key: name, value: meeting) in meetings.entries) {
      for (final round in [1]) {
        engine.calls.clear();
        final started = DateTime.fromMillisecondsSinceEpoch(
          meeting['startedAt'] as int,
        );
        final watch = Stopwatch()..start();
        final outline =
            await MeetingOutliner(
              engine: engine,
              model: PlatformDeviceModel.gemma,
              now: () => started,
            ).outline(
              about: MeetingAbout(
                title: meeting['title'] as String,
                startedAt: started,
              ),
              segments: [
                for (final s in meeting['segments'] as List)
                  TranscriptSegment.fromJson(s)!,
              ],
              durationMs: meeting['durationMs'] as int,
            );
        final all = watch.elapsedMilliseconds;
        final checks = engine.calls.where((c) => c.check);
        final checkMs = checks.fold(0, (sum, c) => sum + c.ms);
        final writeMs = all - checkMs;
        _finding(
          '$name round $round '
          '(${((meeting['durationMs'] as int) / 60000).toStringAsFixed(1)} min): '
          'outline $all ms; written in $writeMs ms; ${checks.length} checks '
          'took $checkMs ms (+${(checkMs * 100 / writeMs).toStringAsFixed(0)}%); '
          'each ${checks.map((c) => c.ms).join(', ')}; '
          '${outline.decisions.length} decisions, ${outline.todos.length} to-dos',
        );
      }
    }
  }, timeout: const Timeout(Duration(minutes: 40)));
}
