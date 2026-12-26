import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/page_suggestions.dart';
import 'package:kapy_notes/recaps/recap_period.dart';

/// What the ask bar suggests on each tab (KAP-1000): only what its source is
/// there for, never more than three, and the note titles quoted.
void main() {
  final now = DateTime(2027, 1, 8, 10, 15);
  RecapPeriod period(DateTime day, RecapKind kind) =>
      RecapPeriod.containing(day, kind, firstWeekday: DateTime.monday);
  final yesterday = period(DateTime(2027, 1, 7), RecapKind.day);
  final week = period(DateTime(2027, 1, 8), RecapKind.week);

  List<String> texts(List<KapyPageSuggestion> suggestions) => [
    for (final suggestion in suggestions) suggestion.text,
  ];

  group('Notes', () {
    test('yesterday, the note last written, and the week', () {
      final suggestions = kapyPageSuggestions(
        KapyPage.notes,
        KapyPageFacts(
          now: now,
          yesterday: yesterday,
          lastNoteToday: (id: 'n1', title: 'Call with Arjun'),
          week: week,
        ),
      );
      expect(texts(suggestions), [
        'What’s still open from yesterday?',
        'Sum up “Call with Arjun”',
        'Catch me up on this week',
      ]);
      expect(suggestions[0].period, yesterday);
      expect(suggestions[1].noteId, 'n1');
      expect(suggestions[2].period, week);
    });

    test('each goes when what it is about is missing', () {
      expect(
        kapyPageSuggestions(KapyPage.notes, KapyPageFacts(now: now)),
        isEmpty,
      );
      expect(
        texts(
          kapyPageSuggestions(
            KapyPage.notes,
            KapyPageFacts(now: now, lastNoteToday: (id: 'n', title: '  ')),
          ),
        ),
        isEmpty,
      );
    });

    test('a long title is cut short inside its quotes, on one line', () {
      final suggestions = kapyPageSuggestions(
        KapyPage.notes,
        KapyPageFacts(
          now: now,
          lastNoteToday: (
            id: 'n',
            title:
                'A very long title\nthat runs over two lines and then some more',
          ),
        ),
      );
      final text = suggestions.single.text;
      expect(text, startsWith('Sum up “A very long title that runs'));
      expect(text, endsWith('…”'));
      expect(text, isNot(contains('\n')));
    });
  });

  group('Tasks', () {
    test('what to do first, the busiest note, and the week’s ticks', () {
      final suggestions = kapyPageSuggestions(
        KapyPage.tasks,
        KapyPageFacts(
          now: now,
          openTasksToday: 6,
          busiestNote: (id: 'lisbon', title: 'Lisbon trip'),
          doneThisWeek: week,
        ),
      );
      expect(texts(suggestions), [
        'What should I do first?',
        'What’s left in “Lisbon trip”?',
        'What did I get done this week?',
      ]);
      expect(suggestions[1].noteId, 'lisbon');
      expect(suggestions[2].period, week);
    });

    test('one task left is nothing to put first', () {
      expect(
        kapyPageSuggestions(
          KapyPage.tasks,
          KapyPageFacts(now: now, openTasksToday: 1),
        ),
        isEmpty,
      );
    });
  });

  group('Calendar', () {
    test('the next meeting, what was agreed last time, and the afternoon', () {
      final suggestions = kapyPageSuggestions(
        KapyPage.calendar,
        KapyPageFacts(
          now: now,
          nextMeeting: 'Call with Arjun',
          nextPerson: 'Arjun',
          lastWithPerson: (id: 'last', title: 'Pricing call'),
          laterToday: true,
        ),
      );
      expect(texts(suggestions), [
        'Get me ready for “Call with Arjun”',
        'What did Arjun and I agree on last time?',
        'What’s on this afternoon?',
      ]);
      expect(suggestions[1].noteId, 'last');
    });

    test('no earlier note with them, no question about last time', () {
      expect(
        texts(
          kapyPageSuggestions(
            KapyPage.calendar,
            KapyPageFacts(now: now, nextMeeting: 'Standup', nextPerson: 'Asha'),
          ),
        ),
        ['Get me ready for “Standup”'],
      );
    });

    test('the afternoon only while there is one left', () {
      final evening = DateTime(2027, 1, 8, 18);
      expect(
        kapyPageSuggestions(
          KapyPage.calendar,
          KapyPageFacts(now: evening, laterToday: true),
        ),
        isEmpty,
      );
    });
  });

  test('never more than three', () {
    expect(kapyMostSuggestions, 3);
  });

  test('inside a note: tasks, a summary, and the follow-up to whoever met', () {
    expect(texts(kapyNoteSuggestions(person: 'Arjun')), [
      'Make tasks from this',
      'Sum it up',
      'Write the follow-up to Arjun',
    ]);
    expect(texts(kapyNoteSuggestions()), ['Make tasks from this', 'Sum it up']);
  });
}
