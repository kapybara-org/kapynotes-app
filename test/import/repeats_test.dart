import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/data/task_repeat.dart';
import 'package:kapy_notes/import/repeats.dart';

/// A Wednesday.
final _due = DateTime(2027, 1, 6);

TaskRepeat _weekly(List<int> days, {int interval = 1, int weekStart = 1}) =>
    TaskRepeat(
      every: RepeatEvery.week,
      interval: interval,
      days: days,
      start: _due,
      weekStart: weekStart,
    );

void main() {
  group('TickTick’s RRULE', () {
    for (final (rrule, rule) in [
      ('RRULE:FREQ=DAILY', TaskRepeat(every: RepeatEvery.day, start: _due)),
      (
        'RRULE:FREQ=DAILY;INTERVAL=3',
        TaskRepeat(every: RepeatEvery.day, interval: 3, start: _due),
      ),
      ('RRULE:FREQ=DAILY;BYDAY=MO,TU,WE,TH,FR', _weekly([1, 2, 3, 4, 5])),
      ('FREQ=WEEKLY', _weekly([3])),
      (
        'RRULE:FREQ=WEEKLY;INTERVAL=2;BYDAY=MO,TH;WKST=SU',
        _weekly([1, 4], interval: 2, weekStart: 7),
      ),
      (
        'RRULE:FREQ=MONTHLY',
        TaskRepeat(every: RepeatEvery.month, monthDay: 6, start: _due),
      ),
      (
        'RRULE:FREQ=MONTHLY;BYMONTHDAY=-1',
        TaskRepeat(every: RepeatEvery.month, monthDay: 31, start: _due),
      ),
      (
        'RRULE:FREQ=MONTHLY;BYDAY=2TU',
        TaskRepeat(
          every: RepeatEvery.month,
          nth: const MonthWeekday(2, 2),
          start: _due,
        ),
      ),
      (
        'RRULE:FREQ=MONTHLY;BYDAY=FR;BYSETPOS=-1',
        TaskRepeat(
          every: RepeatEvery.month,
          nth: const MonthWeekday(-1, 5),
          start: _due,
        ),
      ),
      ('RRULE:FREQ=YEARLY', TaskRepeat(every: RepeatEvery.year, start: _due)),
      (
        'RRULE:FREQ=YEARLY;BYMONTH=3;BYMONTHDAY=1',
        TaskRepeat(every: RepeatEvery.year, start: DateTime(2027, 3, 1)),
      ),
      (
        'RRULE:FREQ=YEARLY;BYMONTH=11;BYDAY=4TH',
        TaskRepeat(
          every: RepeatEvery.month,
          interval: 12,
          nth: const MonthWeekday(4, 4),
          start: DateTime(2027, 11, 25),
        ),
      ),
      (
        'RRULE:FREQ=DAILY;UNTIL=20270131T000000Z',
        TaskRepeat(
          every: RepeatEvery.day,
          start: _due,
          endsOn: DateTime(2027, 1, 31),
        ),
      ),
      (
        'RRULE:FREQ=WEEKLY;COUNT=5',
        TaskRepeat(
          every: RepeatEvery.week,
          days: [3],
          start: _due,
          endsAfter: 5,
        ),
      ),
    ]) {
      test('$rrule is a real repeat', () {
        expect(repeatOfRrule(rrule, _due), rule);
      });
    }

    for (final rrule in [
      'RRULE:FREQ=HOURLY',
      'RRULE:FREQ=DAILY;INTERVAL=150',
      'RRULE:FREQ=DAILY;INTERVAL=2;BYDAY=MO',
      'RRULE:FREQ=MONTHLY;BYDAY=1MO,3MO',
      'RRULE:FREQ=WEEKLY;BYHOUR=9',
      'RRULE:FREQ=DAILY;COUNT=0',
      'not a rule',
      '',
    ]) {
      test('"$rrule" is left to words', () {
        expect(repeatOfRrule(rrule, _due), isNull);
      });
    }
  });

  group('Reminders’ EventKit rule', () {
    for (final (name, json, rule) in [
      (
        'daily',
        <String, Object?>{'frequency': 'daily', 'interval': 1},
        TaskRepeat(every: RepeatEvery.day, start: _due),
      ),
      (
        'every 2 weeks on Monday and Thursday, weeks from Sunday',
        <String, Object?>{
          'frequency': 'weekly',
          'interval': 2,
          'weekdays': [2, 5],
          'firstWeekday': 1,
        },
        _weekly([1, 4], interval: 2, weekStart: 7),
      ),
      (
        'monthly on the 15th',
        <String, Object?>{
          'frequency': 'monthly',
          'interval': 1,
          'monthDays': [15],
        },
        TaskRepeat(every: RepeatEvery.month, monthDay: 15, start: _due),
      ),
      (
        'monthly on the last Friday',
        <String, Object?>{
          'frequency': 'monthly',
          'interval': 1,
          'weekdays': [6],
          'weekNumbers': [-1],
        },
        TaskRepeat(
          every: RepeatEvery.month,
          nth: const MonthWeekday(-1, 5),
          start: _due,
        ),
      ),
      (
        'monthly on the second Tuesday, by set position',
        <String, Object?>{
          'frequency': 'monthly',
          'interval': 1,
          'weekdays': [3],
          'setPositions': [2],
        },
        TaskRepeat(
          every: RepeatEvery.month,
          nth: const MonthWeekday(2, 2),
          start: _due,
        ),
      ),
      (
        'yearly',
        <String, Object?>{'frequency': 'yearly', 'interval': 1},
        TaskRepeat(every: RepeatEvery.year, start: _due),
      ),
      (
        'yearly on the first Monday of September',
        <String, Object?>{
          'frequency': 'yearly',
          'interval': 1,
          'weekdays': [2],
          'weekNumbers': [1],
          'months': [9],
        },
        TaskRepeat(
          every: RepeatEvery.month,
          interval: 12,
          nth: const MonthWeekday(1, 1),
          start: DateTime(2027, 9, 6),
        ),
      ),
      (
        'daily, 3 times',
        <String, Object?>{
          'frequency': 'daily',
          'interval': 1,
          'end': {'count': 3},
        },
        TaskRepeat(every: RepeatEvery.day, start: _due, endsAfter: 3),
      ),
    ]) {
      test('$name is a real repeat', () {
        expect(repeatOfEventKit(json, _due), rule);
      });
    }

    for (final (name, json) in [
      (
        'every 200 days',
        <String, Object?>{'frequency': 'daily', 'interval': 200},
      ),
      (
        'monthly on the 1st and the 15th',
        <String, Object?>{
          'frequency': 'monthly',
          'interval': 1,
          'monthDays': [1, 15],
        },
      ),
      (
        'weekly in March only',
        <String, Object?>{
          'frequency': 'weekly',
          'interval': 1,
          'months': [3],
        },
      ),
    ]) {
      test('$name is left to words', () {
        expect(repeatOfEventKit(json, _due), isNull);
      });
    }
  });

  group('Todoist’s words', () {
    for (final (words, rule) in [
      ('every day', TaskRepeat(every: RepeatEvery.day, start: _due)),
      ('daily', TaskRepeat(every: RepeatEvery.day, start: _due)),
      (
        'every other day',
        TaskRepeat(every: RepeatEvery.day, interval: 2, start: _due),
      ),
      ('every week', _weekly([3])),
      (
        'every sat',
        TaskRepeat(
          every: RepeatEvery.week,
          days: [6],
          start: DateTime(2027, 1, 9),
        ),
      ),
      (
        'every mon, fri',
        TaskRepeat(
          every: RepeatEvery.week,
          days: [1, 5],
          start: DateTime(2027, 1, 8),
        ),
      ),
      ('every weekday', _weekly([1, 2, 3, 4, 5])),
      (
        'every 3 weeks',
        TaskRepeat(
          every: RepeatEvery.week,
          interval: 3,
          days: [3],
          start: _due,
        ),
      ),
      (
        'every 15th',
        TaskRepeat(
          every: RepeatEvery.month,
          monthDay: 15,
          start: DateTime(2027, 1, 15),
        ),
      ),
      (
        'every last day',
        TaskRepeat(
          every: RepeatEvery.month,
          monthDay: 31,
          start: DateTime(2027, 1, 31),
        ),
      ),
      (
        'every last friday',
        TaskRepeat(
          every: RepeatEvery.month,
          nth: const MonthWeekday(-1, 5),
          start: DateTime(2027, 1, 29),
        ),
      ),
      (
        'every jan 1',
        TaskRepeat(every: RepeatEvery.year, start: DateTime(2028, 1, 1)),
      ),
      (
        'every 25 december',
        TaskRepeat(every: RepeatEvery.year, start: DateTime(2027, 12, 25)),
      ),
    ]) {
      test('"$words" is a real repeat from its next date', () {
        final read = repeatOfWords(words, _due);
        expect(read?.rule, rule);
        expect(read?.first, rule.start);
      });
    }

    for (final words in [
      'every! week',
      'every 3 hours',
      'every day starting jan 10',
      'every 150 days',
      'tomorrow',
      'every blue moon',
    ]) {
      test('"$words" is left to words', () {
        expect(repeatOfWords(words, _due), isNull);
      });
    }
  });

  group('To Do’s words, for a repeat it keeps as words', () {
    test('say the pattern plainly', () {
      expect(
        graphRepeatWords({
          'pattern': {
            'type': 'weekly',
            'interval': 2,
            'daysOfWeek': ['monday', 'thursday'],
          },
        }),
        'Every 2 weeks on Monday and Thursday',
      );
      expect(
        graphRepeatWords({
          'pattern': {
            'type': 'relativeYearly',
            'interval': 1,
            'daysOfWeek': ['monday'],
            'index': 'last',
            'month': 5,
          },
        }),
        'Every year on the last Monday of May',
      );
      expect(graphRepeatWords({'pattern': 'nonsense'}), isNull);
    });
  });
}
