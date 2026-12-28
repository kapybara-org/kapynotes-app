import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/answer_engine.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/data/note_attachment.dart';
import 'package:kapy_notes/meetings/meeting_outline.dart';
import 'package:kapy_notes/meetings/meeting_words.dart';

import '../recaps/recap_fixtures.dart';

final _about = MeetingAbout(
  title: 'Weekly design sync',
  startedAt: DateTime(2027, 1, 8, 10, 15),
  people: const ['Arjun Mehta', 'Priya Shah'],
);

const _device = KapyModel(
  kind: KapyModelKind.device,
  id: 'gemma',
  label: 'On this device',
);

String _answer({
  String summary = 'Launch moves to Fri 22 Jan.',
  List<Map<String, Object?>> decisions = const [],
  List<Map<String, Object?>> todos = const [],
  List<Map<String, Object?>> timeline = const [],
}) => jsonEncode({
  'summary': summary,
  'decisions': decisions,
  'todos': todos,
  'timeline': timeline,
});

List<TranscriptSegment> _words(int count, {int every = 4000}) => [
  for (var i = 0; i < count; i++)
    TranscriptSegment(
      s: i * every,
      e: i * every + 3000,
      t: 'Line number $i of the meeting, said aloud.',
      speaker: i.isEven ? meetingOthers : meetingYou,
    ),
];

void main() {
  test('the question fits what Kapy AI Cloud takes', () {
    expect(MeetingOutliner.question.length, lessThan(2000));
  });

  test('times as said, to-dos with who and when, read from the answer', () async {
    final engine = ScriptedEngine([
      '```json\n${_answer(decisions: [
        {'at': '16:00', 'text': 'Launch on Fri 22 Jan, not the 15th'},
        {'at': '99:00', 'text': 'Said after the end'},
      ], todos: [
        {'text': 'Confirm the launch date with the store', 'who': 'Priya', 'due': '2027-01-11'},
        {'text': 'Send Priya the new screenshots', 'who': 'You', 'due': 'today'},
      ], timeline: [
        {'at': '0:00', 'text': 'Where the launch stands'},
        {'at': 'soon', 'text': 'No time'},
      ])}\n```',
    ]);
    final outline = await MeetingOutliner(
      engine: engine,
      model: KapyModel.cloud,
      now: () => DateTime(2027, 1, 8, 11),
    ).outline(about: _about, segments: _words(10), durationMs: 42 * 60000);
    expect(outline.summary, 'Launch moves to Fri 22 Jan.');
    expect(outline.decisions, [
      const MeetingMoment(960000, 'Launch on Fri 22 Jan, not the 15th'),
    ]);
    expect(outline.todos, [
      const MeetingTodo(
        'Confirm the launch date with the store',
        who: 'Priya',
        due: '2027-01-11',
      ),
      const MeetingTodo('Send Priya the new screenshots', who: 'You'),
    ]);
    expect(outline.timeline, [
      const MeetingMoment(0, 'Where the launch stands'),
    ]);
    expect(outline.engine, 'cloud');
    final read = engine.asked.single.notes.single.text;
    expect(read, contains('Guests: Arjun Mehta, Priya Shah'));
    expect(read, contains('Date: 2027-01-08'));
    expect(read, contains('[0:00] The others: Line number 0'));
  });

  test('an answer that isn’t an outline is asked once more', () async {
    final engine = ScriptedEngine(['Sure! Here is a summary.', _answer()]);
    final outline = await MeetingOutliner(
      engine: engine,
      model: KapyModel.cloud,
    ).outline(about: _about, segments: _words(3), durationMs: 60000);
    expect(outline.summary, 'Launch moves to Fri 22 Jan.');
    expect(engine.asked, hasLength(2));
  });

  test('twice not an outline gives up', () {
    final engine = ScriptedEngine(['no', 'still no']);
    expect(
      MeetingOutliner(
        engine: engine,
        model: KapyModel.cloud,
      ).outline(about: _about, segments: _words(3), durationMs: 60000),
      throwsA(isA<MeetingOutlineUnreadable>()),
    );
  });

  test('a model out of reach says so to whoever asked', () {
    final engine = ScriptedEngine([const AnswerOffline()]);
    expect(
      MeetingOutliner(
        engine: engine,
        model: KapyModel.cloud,
      ).outline(about: _about, segments: _words(3), durationMs: 60000),
      throwsA(isA<AnswerOffline>()),
    );
  });

  test('a long meeting goes in parts, then one summary of them', () async {
    final engine = ScriptedEngine()
      ..reply = (request) => request.question == MeetingOutliner.question
          ? _answer(
              summary: 'A part.',
              decisions: [
                {'at': '0:04', 'text': 'One decision'},
              ],
            )
          : 'The whole meeting, in one.';
    final segments = _words(1800, every: 4000);
    final outliner = MeetingOutliner(engine: engine, model: _device);
    final outline = await outliner.outline(
      about: _about,
      segments: segments,
      durationMs: 2 * 3600000,
    );
    final parts = engine.asked
        .where((r) => r.question == MeetingOutliner.question)
        .toList();
    expect(parts.length, greaterThan(1));
    for (final part in parts) {
      final words = part.notes.single.text;
      expect(words.length, lessThan(outliner.partChars + 400));
    }
    expect(engine.asked.last.question, isNot(MeetingOutliner.question));
    expect(outline.summary, 'The whole meeting, in one.');
    expect(
      outline.decisions,
      hasLength(1),
      reason: 'the same decision, found in every part, is kept once',
    );
  });

  // KAP-1009: Gemma, under Kapy AI's chat rules and a chat's room, answered
  // something that never read as an outline on a real Mac.
  test('a device model gets the outline\'s own instructions and room for '
      'the whole answer; Kapy AI Cloud is asked as before', () async {
    final device = ScriptedEngine([_answer()]);
    await MeetingOutliner(
      engine: device,
      model: _device,
    ).outline(about: _about, segments: _words(10), durationMs: 60000);
    final asked = device.asked.single;
    expect(asked.ownInstructions, contains('one JSON object'));
    expect(instructionsFor(asked), asked.ownInstructions);
    expect(asked.answerTokens, MeetingOutliner.deviceAnswerTokens);

    final cloud = ScriptedEngine([_answer()]);
    await MeetingOutliner(
      engine: cloud,
      model: KapyModel.cloud,
    ).outline(about: _about, segments: _words(10), durationMs: 60000);
    expect(cloud.asked.single.question, MeetingOutliner.question);
    expect(cloud.asked.single.answerTokens, isNull);
  });

  test('items in any script are each kept, and only a repeat goes', () async {
    final outline = await MeetingOutliner(
      engine: ScriptedEngine([
        _answer(
          decisions: [
            {'at': '1:00', 'text': 'Запуск переносим на пятницу'},
            {'at': '2:00', 'text': 'Бюджет утверждён'},
            {'at': '3:00', 'text': '予算を承認した'},
            {'at': '4:00', 'text': 'бюджет утверждён.'},
          ],
          todos: [
            {'text': 'Отправить баннеры', 'who': 'Даниил'},
            {'text': 'Позвонить клиенту', 'who': 'Мария'},
          ],
        ),
      ]),
      model: _device,
    ).outline(about: _about, segments: _words(10), durationMs: 600000);
    expect(
      [for (final d in outline.decisions) d.t],
      ['Запуск переносим на пятницу', 'Бюджет утверждён', '予算を承認した'],
    );
    expect(outline.todos, hasLength(2));
  });

  test(
    'a device model\'s to-dos keep the words as said but no due date',
    () async {
      final outline = await MeetingOutliner(
        engine: ScriptedEngine([
          _answer(
            todos: [
              {
                'text': 'Send the banners by Monday',
                'who': 'Daniel',
                'due': '2026-12-22',
              },
            ],
          ),
        ]),
        model: _device,
      ).outline(about: _about, segments: _words(10), durationMs: 60000);
      expect(outline.todos, [
        const MeetingTodo('Send the banners by Monday', who: 'Daniel'),
      ]);
    },
  );

  test('an answer with a small slip, or cut off, still reads', () async {
    final whole = _answer(
      decisions: [
        {'at': '0:10', 'text': 'Launch on the 22nd'},
      ],
      todos: [
        {
          'text': 'Send the screenshots, by Friday',
          'who': 'Daniel',
          'due': null,
        },
        {'text': 'Book the review with legal', 'who': 'You', 'due': null},
      ],
      timeline: [
        {'at': '0:00', 'text': 'The launch date'},
        {'at': '0:40', 'text': 'The budget'},
      ],
    );
    final trailing = whole.replaceFirst(']}', '],}');
    final cut = whole.substring(0, whole.indexOf('The budget') + 4);
    for (final (name, raw) in [
      ('a comma before the end', 'Here it is: $trailing'),
      ('cut off in the timeline', cut),
    ]) {
      final outline = await MeetingOutliner(
        engine: ScriptedEngine([raw]),
        model: _device,
      ).outline(about: _about, segments: _words(20), durationMs: 120000);
      expect(outline.summary, 'Launch moves to Fri 22 Jan.', reason: name);
      expect(outline.decisions, hasLength(1), reason: name);
      expect(outline.todos, hasLength(2), reason: name);
      expect(
        outline.timeline.map((m) => m.t),
        contains('The launch date'),
        reason: name,
      );
    }
    expect(readLooseJson('{"summary": "cut in the mid'), isNull);
    expect(
      readLooseJson('{"summary": "Lists like [a, ] stay as said", "x": [1,]}'),
      {
        'summary': 'Lists like [a, ] stay as said',
        'x': [1],
      },
      reason: 'a repair never reaches inside a whole string',
    );
    expect(
      readLooseJson(
        '{"summary": "Fine.", "todos": [{"text": "Say \\"hi\\", then go"',
      ),
      {
        'summary': 'Fine.',
        'todos': [
          {'text': 'Say "hi", then go'},
        ],
      },
      reason: 'an escaped quote doesn\'t end the string',
    );
    expect(readLooseJson('{"summary": "Fine.", "decisions":'), {
      'summary': 'Fine.',
    });
    expect(readLooseJson('no object at all'), isNull);
  });

  test('a clock reads back to its milliseconds', () {
    expect(meetingMsOf('0:04'), 4000);
    expect(meetingMsOf('16:00'), 960000);
    expect(meetingMsOf('1:02:05'), 3725000);
    expect(meetingMsOf('1:75'), isNull);
    expect(meetingMsOf('later'), isNull);
    expect(meetingMsOf(12), isNull);
    expect(meetingMsOf(meetingClock(5025000)), 5025000);
  });
}
