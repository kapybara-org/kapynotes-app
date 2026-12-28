import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/follow_ups.dart';
import 'package:kapy_notes/ai/kapy_ai.dart';
import 'package:kapy_notes/ai/note_actions.dart';

KapyMessage _answer(String text, {KapyEnd? end, KapyAct? act}) => KapyMessage(
  id: 'a',
  role: KapyRole.assistant,
  text: text,
  at: DateTime(2026, 12, 5),
  end: end,
  act: act,
);

List<String> _labels(String text, {String? note}) => [
  for (final followUp in followUpsFor(_answer(text), note: note))
    followUp.label,
];

void main() {
  final long = List.filled(20, 'A sentence about the trip budget.').join(' ');

  test('a short answer offers nothing: a number, a not-found or a date', () {
    for (final short in [
      '350',
      "I couldn't find that in your notes.",
      'It was on 3 December.',
    ]) {
      expect(_labels(short), isEmpty, reason: short);
      expect(_labels(short, note: 'Trip'), isEmpty, reason: short);
    }
  });

  test('a long answer offers a shorter one', () {
    expect(_labels(long), ['Shorter']);
  });

  test('a list offers its items as tasks: in the note asked about, or in a '
      'new note', () {
    const list = 'Still to pack:\n- rain jacket\n- adapter\n- sunscreen';
    expect(_labels(list, note: 'Trip\n\nBook the train'), ['Add as tasks']);
    expect(_labels(list), ['Save as tasks']);
    expect(_labels('$long\n\n1. Book the tram\n2. Ask Maria'), [
      'Shorter',
      'Save as tasks',
    ]);
  });

  test(
    'a list that is already tasks, or one line, is not offered as tasks',
    () {
      expect(_labels('- [ ] rain jacket\n- [x] adapter\n☐ sunscreen'), isEmpty);
      expect(_labels('Only one:\n- rain jacket'), isEmpty);
    },
  );

  test('lines of code are never offered as tasks', () {
    expect(
      _labels('Run this:\n```sh\n- install\n- build\n- ship\n```'),
      isEmpty,
    );
    expect(_labels('Run this:\n~~~\n- install\n- build'), isEmpty);
    expect(
      _labels('Run this:\n```\n- install\n```\nThen:\n- call Ana\n- book'),
      ['Save as tasks'],
    );
  });

  test("the note's own lines are not offered to that note again", () {
    const note = 'Packing\n- [ ] Rain jacket\n☐ adapter\n1. sunscreen';
    const left = 'Still to pack:\n- rain jacket\n- adapter\n- sunscreen';
    expect(_labels(left, note: note), isEmpty);
    expect(_labels('$left\n- hat', note: note), isEmpty);
    expect(_labels('$left\n- hat\n- boots', note: note), ['Add as tasks']);
    expect(_labels(left), ['Save as tasks']);
  });

  test('nothing after a change, or an answer stopped or cut', () {
    final list = '$long\n- a\n- b';
    for (final end in KapyEnd.values) {
      expect(followUpsFor(_answer(list, end: end), note: ''), isEmpty);
    }
    expect(
      followUpsFor(
        _answer(
          list,
          act: const KapyAct(status: KapyActStatus.applied, noteId: 'n1'),
        ),
        note: '',
      ),
      isEmpty,
    );
    expect(
      followUpsFor(
        KapyMessage(
          id: 'q',
          role: KapyRole.user,
          text: list,
          at: DateTime(2026, 12, 5),
        ),
        note: '',
      ),
      isEmpty,
    );
  });

  test('Shorter asks about the answer and changes no note; only the tasks '
      'ask for a change, to this note or a new one', () {
    final all = {
      for (final note in ['', null])
        for (final text in [
          long,
          '- rain jacket\n- adapter',
          '$long\n- a\n- b',
        ])
          ...followUpsFor(_answer(text), note: note),
    };
    expect(all.map((followUp) => followUp.label).toSet(), {
      'Shorter',
      'Add as tasks',
      'Save as tasks',
    });
    for (final followUp in all) {
      final tasks = followUp.label.endsWith('as tasks');
      expect(asksForChange(followUp.question), tasks, reason: followUp.label);
      expect(
        asksForNote(followUp.question),
        followUp.label == 'Save as tasks',
        reason: followUp.label,
      );
    }
  });
}
