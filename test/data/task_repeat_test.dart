import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/data/task_repeat.dart';

DateTime d(int y, int m, int day) => DateTime(y, m, day);

List<DateTime> run(TaskRepeat rule, DateTime from, int n) {
  final out = <DateTime>[];
  var at = rule.onOrAfter(from);
  while (at != null && out.length < n) {
    out.add(at);
    at = rule.nextAfter(at);
  }
  return out;
}

void main() {
  group('dates', () {
    test('every day, and every 3 days counted from the start', () {
      expect(
        TaskRepeat.daily(d(2026, 12, 30)).nextAfter(d(2026, 12, 31)),
        d(2027, 1, 1),
      );
      final three = TaskRepeat(
        every: RepeatEvery.day,
        interval: 3,
        start: d(2026, 12, 1),
      );
      expect(run(three, d(2026, 12, 2), 3), [
        d(2026, 12, 4),
        d(2026, 12, 7),
        d(2026, 12, 10),
      ]);
      expect(three.fallsOn(d(2026, 12, 5)), isFalse);
    });

    test('every weekday skips the weekend', () {
      final rule = TaskRepeat.weekdays(d(2026, 12, 11));
      expect(rule.nextAfter(d(2026, 12, 11)), d(2026, 12, 14));
      expect(rule.short, 'Every weekday');
    });

    test(
      'every 2 weeks on Monday and Thursday counts weeks from the rule\'s '
      'week start, so devices that start the week on different days agree',
      () {
        final monday = TaskRepeat(
          every: RepeatEvery.week,
          interval: 2,
          days: [4, 1],
          start: d(2026, 12, 7),
        );
        expect(run(monday, d(2026, 12, 7), 4), [
          d(2026, 12, 7),
          d(2026, 12, 10),
          d(2026, 12, 21),
          d(2026, 12, 24),
        ]);
        expect(monday.short, 'Every 2 weeks on Monday and Thursday');
        final sunday = monday.copyWith(weekStart: DateTime.sunday);
        expect(run(sunday, d(2026, 12, 7), 4), [
          d(2026, 12, 7),
          d(2026, 12, 10),
          d(2026, 12, 21),
          d(2026, 12, 24),
        ]);
        expect(sunday.short, 'Every 2 weeks on Monday and Thursday');
      },
    );

    test('the 31st takes the last day of a shorter month and comes back', () {
      final rule = TaskRepeat.monthly(d(2027, 1, 31));
      expect(run(rule, d(2027, 1, 31), 5), [
        d(2027, 1, 31),
        d(2027, 2, 28),
        d(2027, 3, 31),
        d(2027, 4, 30),
        d(2027, 5, 31),
      ]);
      expect(rule.short, 'Every month on the 31st');
      final leap = TaskRepeat.monthly(d(2028, 1, 30));
      expect(leap.nextAfter(d(2028, 1, 30)), d(2028, 2, 29));
      expect(leap.nextAfter(d(2028, 2, 29)), d(2028, 3, 30));
    });

    test('the first Monday, and the last Friday, of a month', () {
      final first = TaskRepeat(
        every: RepeatEvery.month,
        nth: const MonthWeekday(1, 1),
        start: d(2026, 12, 7),
      );
      expect(run(first, d(2026, 12, 8), 2), [d(2027, 1, 4), d(2027, 2, 1)]);
      expect(first.short, 'Every month on the first Monday');
      final last = TaskRepeat(
        every: RepeatEvery.month,
        nth: const MonthWeekday(-1, 5),
        start: d(2026, 12, 25),
      );
      expect(run(last, d(2026, 12, 1), 3), [
        d(2026, 12, 25),
        d(2027, 1, 29),
        d(2027, 2, 26),
      ]);
      expect(last.short, 'Every month on the last Friday');
    });

    test('29 February is 28 February in other years', () {
      final rule = TaskRepeat.yearly(d(2028, 2, 29));
      expect(run(rule, d(2028, 2, 29), 3), [
        d(2028, 2, 29),
        d(2029, 2, 28),
        d(2030, 2, 28),
      ]);
      expect(rule.short, 'Every year on 29 February');
    });

    test('nothing after the end, whether a day or a count', () {
      final until = TaskRepeat(
        every: RepeatEvery.day,
        start: d(2026, 12, 29),
        endsOn: d(2026, 12, 31),
      );
      expect(run(until, d(2026, 12, 1), 9), [
        d(2026, 12, 29),
        d(2026, 12, 30),
        d(2026, 12, 31),
      ]);
      expect(until.nextAfter(d(2026, 12, 31)), isNull);
      expect(until.summary, 'Every day, until 31 December');
      final twice = TaskRepeat.weekly(d(2026, 12, 11)).copyWith(endsAfter: 2);
      expect(run(twice, d(2026, 12, 1), 9), [d(2026, 12, 11), d(2026, 12, 18)]);
      expect(twice.lastDate, d(2026, 12, 18));
      expect(twice.summary, 'Every Friday, 2 times');
    });

    test('a new day starts the series again, keeping only the dates still to '
        'come of a count', () {
      final rule = TaskRepeat.weekly(d(2026, 12, 11)).copyWith(endsAfter: 4);
      final moved = rule.startingOn(d(2026, 12, 23), follow: true);
      expect(moved.days, [DateTime.wednesday]);
      expect(moved.start, d(2026, 12, 23));
      expect(moved.endsAfter, 2);
    });

    test('dates are days, so a clock change never moves one', () {
      // Europe and the US change their clocks in these weeks.
      final rule = TaskRepeat.daily(d(2027, 3, 6));
      expect(run(rule, d(2027, 3, 6), 30).length, 30);
      expect(run(rule, d(2027, 3, 6), 30).last, d(2027, 4, 4));
      for (final day in run(rule, d(2027, 10, 25), 14)) {
        expect([day.hour, day.minute], [0, 0]);
      }
    });
  });

  group('the record', () {
    test('round-trips, ends and later fields included', () {
      final rules = [
        TaskRepeat.daily(d(2026, 12, 12)),
        TaskRepeat.weekdays(d(2026, 12, 12), weekStart: 7),
        TaskRepeat.monthly(d(2026, 12, 31)).copyWith(endsAfter: 6),
        TaskRepeat(
          every: RepeatEvery.month,
          interval: 2,
          nth: const MonthWeekday(-1, 5),
          start: d(2026, 12, 25),
          endsOn: d(2027, 6, 30),
        ),
        TaskRepeat.yearly(d(2028, 2, 29)),
      ];
      for (final rule in rules) {
        final json = jsonDecode(jsonEncode(rule.toJson()));
        expect(TaskRepeat.fromJson(json), rule, reason: '$json');
      }
      final later = {...rules.first.toJson(), 'skipHolidays': true};
      expect(TaskRepeat.fromJson(later)!.toJson()['skipHolidays'], isTrue);
    });

    test('anything this build can\'t read is no rule', () {
      final good = TaskRepeat.weekly(d(2026, 12, 11)).toJson();
      for (final bad in <Map<String, Object?>>[
        {...good, 'every': 'hour'},
        {...good, 'interval': 0},
        {...good, 'interval': 100},
        {...good, 'days': <int>[]},
        {
          ...good,
          'days': [8],
        },
        {...good, 'start': '2026-02-30'},
        {...good, 'weekStart': 0},
        {...good, 'monthDay': 3},
        {
          ...TaskRepeat.daily(d(2026, 12, 1)).toJson(),
          'days': [1],
        },
        {
          ...TaskRepeat.monthly(d(2026, 12, 1)).toJson(),
          'nth': {'week': 1, 'weekday': 1},
        },
        {...TaskRepeat.monthly(d(2026, 12, 1)).toJson(), 'monthDay': 32},
        {
          ...good,
          'ends': {'after': 0},
        },
        {
          ...good,
          'ends': {'after': 3, 'on': '2027-01-01'},
        },
        {...good, 'ends': 'never'},
      ]) {
        expect(TaskRepeat.fromJson(bad), isNull, reason: '$bad');
      }
      expect(TaskRepeat.fromJson('weekly'), isNull);
    });
  });

  group('ticks', () {
    test('merge day by day, the later moment winning whatever its sign, the '
        'same whichever side merges', () {
      final a = {'2026-12-10': 100, '2026-12-11': 300};
      final b = {'2026-12-11': -400, '2026-12-12': 500};
      expect(mergeTicks(a, b), {
        '2026-12-10': 100,
        '2026-12-11': -400,
        '2026-12-12': 500,
      });
      expect(mergeTicks(b, a), mergeTicks(a, b));
      expect(mergeTicks({'2026-12-11': -300}, {'2026-12-11': 300}), {
        '2026-12-11': 300,
      });
      expect(takenDays(mergeTicks(a, b)), [d(2026, 12, 10), d(2026, 12, 12)]);
    });

    test('keep the newest 30 days', () {
      final many = {
        for (var i = 1; i <= 31; i++)
          '2026-12-${i.toString().padLeft(2, '0')}': i,
      };
      final kept = ticksOf(many)!;
      expect(kept.length, taskTicksMax);
      expect(kept.containsKey('2026-12-01'), isFalse);
      expect(mergeTicks(many, {}).length, taskTicksMax);
    });

    test('a payload\'s ticks this build can\'t read are none', () {
      expect(ticksOf({'2026-12-11': 0}), isNull);
      expect(ticksOf({'2026-12-11': 1.5}), isNull);
      expect(ticksOf({'yesterday': 1}), isNull);
      expect(ticksOf(['2026-12-11']), isNull);
    });
  });
}
