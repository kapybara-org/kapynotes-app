import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/asked_span.dart';

void main() {
  // Thursday 17 Dec 2026, 15:00.
  final now = DateTime(2026, 12, 17, 15);
  DateTime d(int month, int day, [int year = 2026]) =>
      DateTime(year, month, day);

  void expectSpan(
    String question,
    DateTime from,
    DateTime to,
    String label, {
    int firstWeekday = DateTime.monday,
  }) {
    final span = askedSpan(question, now, firstWeekday: firstWeekday);
    expect(span, isNotNull, reason: question);
    expect(
      (span!.from, span.to, span.label),
      (from, to, label),
      reason: question,
    );
  }

  test('this, last and next week, from the day weeks start on', () {
    expectSpan('What did I do this week?', d(12, 14), d(12, 21), 'this week');
    expectSpan('Summarise last week', d(12, 7), d(12, 14), 'last week');
    expectSpan(
      'anything planned for next week',
      d(12, 21),
      d(12, 28),
      'next week',
    );
    expectSpan(
      'What did I do this week?',
      d(12, 13),
      d(12, 20),
      'this week',
      firstWeekday: DateTime.sunday,
    );
    expectSpan('the past week', d(12, 11), d(12, 18), 'the last week');
  });

  test('this and last month, a month by name, and this year', () {
    expectSpan(
      'What did I write this month?',
      d(12, 1),
      d(1, 1, 2027),
      'this month',
    );
    expectSpan('Summarise last month', d(11, 1), d(12, 1), 'last month');
    expectSpan('Summarise November', d(11, 1), d(12, 1), 'November 2026');
    expectSpan('what happened in Oct', d(10, 1), d(11, 1), 'October 2026');
    expectSpan(
      'notes from March 2025',
      d(3, 1, 2025),
      d(4, 1, 2025),
      'March 2025',
    );
    expectSpan('what did I do in January', d(1, 1), d(2, 1), 'January 2026');
    expectSpan(
      'What were the big things this year?',
      d(1, 1),
      d(12, 18),
      'this year',
    );
    expectSpan('and last year?', d(1, 1, 2025), d(1, 1), 'last year');
  });

  test('a month in the future of this year is last year’s', () {
    final span = askedSpan(
      'what did I write in December',
      DateTime(2027, 2, 3),
    );
    expect(span!.from, d(12, 1));
  });

  test('since a weekday or a date, the last so many days, and a date', () {
    expectSpan(
      'What have I done since Monday?',
      d(12, 14),
      d(12, 18),
      'since 14 Dec',
    );
    expectSpan('since 1 Dec', d(12, 1), d(12, 18), 'since 1 Dec');
    expectSpan(
      'What happened in the last ten days?',
      d(12, 8),
      d(12, 18),
      'the last 10 days',
    );
    expectSpan('past 2 weeks', d(12, 4), d(12, 18), 'the last 2 weeks');
    expectSpan('the last few days', d(12, 15), d(12, 18), 'the last 3 days');
    expectSpan('What did I do on 3 Dec?', d(12, 3), d(12, 4), '3 Dec');
    expectSpan('December 3rd', d(12, 3), d(12, 4), '3 Dec');
    expectSpan('2026-12-03', d(12, 3), d(12, 4), '3 Dec');
    expectSpan(
      'what did I write on 20 Dec 2025',
      d(12, 20, 2025),
      d(12, 21, 2025),
      '20 Dec 2025',
    );
    expectSpan('what did I do on Monday', d(12, 14), d(12, 15), '14 Dec');
    expectSpan('what did I do on Thursday', d(12, 17), d(12, 18), '17 Dec');
  });

  test('today, yesterday and tomorrow', () {
    expectSpan('what did I write today', d(12, 17), d(12, 18), 'today');
    expectSpan('summarise yesterday', d(12, 16), d(12, 17), 'yesterday');
    expectSpan('what is on tomorrow', d(12, 18), d(12, 19), 'tomorrow');
  });

  test('in Hindi and Hinglish, the way today’s words work', () {
    expectSpan('is hafte maine kya kiya?', d(12, 14), d(12, 21), 'this week');
    expectSpan('pichhle hafte kya hua', d(12, 7), d(12, 14), 'last week');
    expectSpan('पिछले हफ्ते क्या हुआ?', d(12, 7), d(12, 14), 'last week');
    expectSpan('इस हफ़्ते क्या लिखा', d(12, 14), d(12, 21), 'this week');
    expectSpan('is mahine kya likha', d(12, 1), d(1, 1, 2027), 'this month');
    expectSpan('pichhle mahine kya kya hua?', d(11, 1), d(12, 1), 'last month');
    expectSpan(
      'इस महीने मैंने क्या लिखा?',
      d(12, 1),
      d(1, 1, 2027),
      'this month',
    );
    expectSpan('इस साल क्या किया', d(1, 1), d(12, 18), 'this year');
    expectSpan('नवंबर में क्या हुआ', d(11, 1), d(12, 1), 'November 2026');
    expectSpan('somvar se kya kiya', d(12, 14), d(12, 18), 'since 14 Dec');
    expectSpan('सोमवार से क्या किया', d(12, 14), d(12, 18), 'since 14 Dec');
    expectSpan('pichhle 10 din', d(12, 8), d(12, 18), 'the last 10 days');
    expectSpan('पिछले दस दिनों में', d(12, 8), d(12, 18), 'the last 10 days');
    expectSpan('aaj kya likha', d(12, 17), d(12, 18), 'today');
    expectSpan('kal kya kiya', d(12, 16), d(12, 19), 'yesterday and tomorrow');
  });

  test('names no days when it names none, or only a word that is also '
      'everyday English', () {
    for (final question in [
      'When is my dentist appointment?',
      'dentist kab hai?',
      'May I see my notes?',
      'summarise this',
      'what is the dec budget',
      'March on with the plan',
      'how many tasks are open',
    ]) {
      expect(askedSpan(question, now), isNull, reason: question);
    }
  });

  test('the words that name the days come off a question', () {
    expect(
      withoutDayWords('what did I write about running since 3 Dec'),
      'what did I write about running',
    );
    expect(withoutDayWords('Summarise last week'), 'Summarise');
    expect(withoutDayWords('पिछले हफ्ते क्या हुआ?'), 'क्या हुआ?');
  });

  test(
    'a question about what is coming on a weekday reads that coming day',
    () {
      // Thursday 17 Dec: the Saturday ahead is the 19th.
      for (final question in [
        'What do I have on Saturday?',
        "What's on Saturday?",
        'Anything planned on Saturday?',
      ]) {
        final span = askedSpan(question, now);
        expect(span, isNotNull, reason: question);
        expect(
          span!.holds(d(12, 19, 2026).add(const Duration(hours: 10))),
          isTrue,
          reason: '$question: $span',
        );
      }
      for (final question in [
        'What did I do on Saturday?',
        'What happened last Saturday?',
        'Saturday ko kya kiya?',
      ]) {
        final span = askedSpan(question, now)!;
        expect(
          span.holds(d(12, 12, 2026).add(const Duration(hours: 10))),
          isTrue,
          reason: '$question: $span',
        );
      }
    },
  );
}
