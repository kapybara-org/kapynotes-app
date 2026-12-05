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

List<String> _labels(String text, {bool aboutNote = false}) => [
  for (final followUp in followUpsFor(_answer(text), aboutNote: aboutNote))
    followUp.label,
];

void main() {
  final long = List.filled(20, 'A sentence about the trip budget.').join(' ');

  test('a short answer offers more', () {
    expect(_labels('You budgeted 250 for food.'), ['Tell me more']);
  });

  test('a long answer offers a shorter one, and no more', () {
    expect(_labels(long), ['Shorter']);
  });

  test('a list offers its items as tasks: in the note asked about, or in a '
      'new note', () {
    const list = 'Still to pack:\n- rain jacket\n- adapter\n- sunscreen';
    expect(_labels(list, aboutNote: true), ['Add as tasks']);
    expect(_labels(list), ['Save as tasks']);
    expect(_labels('$long\n\n1. Book the tram\n2. Ask Maria'), [
      'Shorter',
      'Save as tasks',
    ]);
  });

  test(
    'a list that is already tasks, or one line, is not offered as tasks',
    () {
      expect(_labels('- [ ] rain jacket\n- [x] adapter\n☐ sunscreen'), [
        'Tell me more',
      ]);
      expect(_labels('Only one:\n- rain jacket'), ['Tell me more']);
    },
  );

  test('nothing after a change, or an answer stopped or cut', () {
    for (final end in KapyEnd.values) {
      expect(followUpsFor(_answer('Partly', end: end), aboutNote: true), []);
    }
    expect(
      followUpsFor(
        _answer(
          'Added.',
          act: const KapyAct(status: KapyActStatus.applied, noteId: 'n1'),
        ),
        aboutNote: true,
      ),
      [],
    );
    expect(
      followUpsFor(
        KapyMessage(
          id: 'q',
          role: KapyRole.user,
          text: 'A question',
          at: DateTime(2026, 12, 5),
        ),
        aboutNote: true,
      ),
      [],
    );
  });

  test('Shorter and Tell me more ask about the answer and change no note; '
      'only the tasks ask for a change, to this note or a new one', () {
    final all = {
      for (final aboutNote in [true, false])
        for (final text in [
          long,
          'Short.',
          '- rain jacket\n- adapter',
          '$long\n- a\n- b',
        ])
          ...followUpsFor(_answer(text), aboutNote: aboutNote),
    };
    expect(all.map((followUp) => followUp.label).toSet(), {
      'Shorter',
      'Tell me more',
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
