// The two stand-ins of the KAPY-292 film, in its build only
// (`--dart-define=KAPY292_FILM=true`, on kapy292/film, which never merges).
//
// GitHub's Macs have none of Apple's on-device speech and no Kapy AI, so:
// - FilmWords writes a track's words down with an open speech model the
//   runner runs (whisper.cpp), over the very file Kapy Notes recorded: the
//   app leaves `<id>.want` holding the track's path in [filmStage], and
//   reads `<id>.json` back.
// - FilmOutline answers the outline's question as the tests' stand-in does,
//   with the film's call written up in advance; only its times are read from
//   the words.
import 'dart:convert';
import 'dart:io';

import '../ai/answer_engine.dart';
import '../ai/kapy_ai.dart';
import '../data/note_attachment.dart';
import '../speech/transcriber.dart';

const bool kapy292Film = bool.fromEnvironment('KAPY292_FILM');

Directory get filmStage =>
    Directory('${Directory.systemTemp.path}/kapy292-stage');

/// What the film's build did, for the run's report: to stdout, which the run
/// keeps, and to a log beside the stand-ins.
void filmLog(String what) {
  final line = '${DateTime.now().toIso8601String()} $what';
  // ignore: avoid_print
  print('KAPY292 $line');
  try {
    File(
      '${Directory.systemTemp.path}/kapy292-app.log',
    ).writeAsStringSync('$line\n', mode: FileMode.append);
  } catch (_) {}
}

class FilmWords implements Transcriber {
  @override
  Future<TranscriberReadiness> readiness() async => filmStage.existsSync()
      ? TranscriberReadiness.ready
      : TranscriberReadiness.unsupported;

  @override
  Future<TranscriptDraft> transcribe({
    required File audio,
    required String requestId,
    String? language,
  }) async {
    final id = '${DateTime.now().microsecondsSinceEpoch}';
    filmLog('words: asking for ${audio.path}');
    final want = File('${filmStage.path}/$id.want.part');
    await want.writeAsString(audio.path);
    await want.rename('${filmStage.path}/$id.want');
    final answer = File('${filmStage.path}/$id.json');
    for (var i = 0; i < 3000 && !answer.existsSync(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    if (!answer.existsSync()) throw StateError('the stand-in never answered');
    final json = jsonDecode(await answer.readAsString()) as Map;
    final segments = <TranscriptSegment>[
      for (final raw in (json['transcription'] as List? ?? const []))
        if (raw case {
          'offsets': {'from': final int from, 'to': final int to},
          'text': final String text,
        })
          if (_spoken(text)) TranscriptSegment(s: from, e: to, t: text.trim()),
    ];
    return TranscriptDraft(
      engine: 'film/whisper.cpp-base.en',
      lang: 'en',
      segments: segments,
    );
  }

  static bool _spoken(String text) {
    final t = text.trim();
    return t.isNotEmpty && !RegExp(r'^[\[(].*[\])]$').hasMatch(t);
  }
}

class FilmOutline implements AnswerEngine {
  static const KapyModel model = KapyModel.cloud;

  @override
  Future<String> answer(KapyModel model, AnswerRequest request) async {
    await Future<void>.delayed(const Duration(milliseconds: 1500));
    final lines = [
      for (final note in request.notes)
        for (final line in note.text.split('\n'))
          if (RegExp(r'^\[(\d+:\d\d)\] ([^:]+): (.*)$').firstMatch(line)
              case final m?)
            (at: m[1]!, who: m[2]!, text: m[3]!.toLowerCase()),
    ];
    String at(List<String> words, String fallback) {
      for (final line in lines) {
        if (words.any(line.text.contains)) return line.at;
      }
      return fallback;
    }

    final today = request.today;
    final monday = today.add(
      Duration(
        days: (DateTime.monday - today.weekday + 7) % 7 == 0
            ? 7
            : (DateTime.monday - today.weekday + 7) % 7,
      ),
    );
    String day(DateTime d) =>
        '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
    return jsonEncode({
      'summary':
          'The launch moves to the twenty-second, as the store pictures '
          'still show the old sidebar. They confirm with the store on '
          'Monday, and you send the new screenshots today.',
      'decisions': [
        {
          'at': at(['twenty', '22'], '0:17'),
          'text': 'Launch on the twenty-second',
        },
      ],
      'todos': [
        {
          'text': 'Confirm the new date with the store',
          'who': null,
          'due': day(monday),
        },
        {'text': 'Send the new screenshots', 'who': 'You', 'due': day(today)},
      ],
      'timeline': [
        {
          'at': at(['morning', 'hear me'], '0:00'),
          'text': 'Hello, and the launch',
        },
        {
          'at': at(['pictures', 'sidebar'], '0:13'),
          'text': 'The store pictures and the date',
        },
        {
          'at': at(['agreed', 'monday'], '0:30'),
          'text': 'Who does what next',
        },
      ],
    });
  }
}
