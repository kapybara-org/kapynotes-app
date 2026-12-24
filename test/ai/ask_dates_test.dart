import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/ai/ask_dates.dart';

void main() {
  // Wednesday 23 December 2026, 14:30.
  final now = DateTime(2026, 12, 23, 14, 30);
  AskWhen? read(String words, {DateTime? modelDay, int? modelMinute}) =>
      readAskWhen(
        words,
        now: now,
        modelDay: modelDay,
        modelMinute: modelMinute,
      );
  AskWhen on(int year, int month, int day, {int? at, bool nextYear = false}) =>
      AskWhen(DateTime(year, month, day), minute: at, nextYear: nextYear);

  group('a day and month', () {
    test('that has passed this year is next year’s', () {
      expect(read('on 7th Dec'), on(2027, 12, 7, nextYear: true));
      expect(read('7 December'), on(2027, 12, 7, nextYear: true));
      expect(read('Dec 7'), on(2027, 12, 7, nextYear: true));
      expect(read('7/12'), on(2027, 12, 7, nextYear: true));
      expect(read('७ दिसंबर'), on(2027, 12, 7, nextYear: true));
    });

    test('still to come is this year’s, and today counts', () {
      expect(read('28th December'), on(2026, 12, 28));
      expect(read('23 Dec'), on(2026, 12, 23));
      expect(read('on the 5th of January'), on(2027, 1, 5));
      expect(read('2 jan ko'), on(2027, 1, 2));
    });

    test('with a year is as written, and one that has passed is none', () {
      expect(read('7 Dec 2027'), on(2027, 12, 7));
      expect(read('7/12/27'), on(2027, 12, 7));
      expect(read('2027-03-01'), on(2027, 3, 1));
      expect(read('7 Dec 2025'), isNull);
      expect(read('1/1/2026'), isNull);
    });

    test('that doesn’t exist is none, never something near it', () {
      expect(read('31 Feb'), isNull);
      expect(read('31 Feb tomorrow'), isNull);
      expect(read('29 Feb'), on(2028, 2, 29));
    });

    test('Formats as the card and the task show it', () {
      expect(on(2027, 12, 7).label, '7 Dec 2027');
      expect(on(2027, 12, 7, at: 17 * 60 + 5).label, '7 Dec 2027, 17:05');
    });
  });

  group('relative days', () {
    test('in English', () {
      expect(read('today'), on(2026, 12, 23));
      expect(read('tomorrow'), on(2026, 12, 24));
      expect(read('day after tomorrow'), on(2026, 12, 25));
      expect(read('in two days'), isNull);
      expect(read('in 2 days'), on(2026, 12, 25));
      expect(read('in 3 weeks'), on(2027, 1, 13));
      expect(read('in 2 months'), on(2027, 2, 23));
      expect(read('next week'), on(2026, 12, 28));
      expect(read('end of the month'), on(2026, 12, 31));
      expect(read('tonight'), on(2026, 12, 23, at: 21 * 60));
      expect(read('in 2 hours'), on(2026, 12, 23, at: 16 * 60 + 30));
    });

    test('weekdays: the next one, and next week’s for “next”', () {
      expect(read('Friday'), on(2026, 12, 25));
      expect(read('this Friday'), on(2026, 12, 25));
      expect(read('next Friday'), on(2027, 1, 1));
      expect(read('next Monday'), on(2026, 12, 28));
      expect(read('Wednesday'), on(2026, 12, 30));
    });

    test('in Hinglish', () {
      expect(read('kal'), on(2026, 12, 24));
      expect(read('parson'), on(2026, 12, 25));
      expect(read('aaj shaam'), on(2026, 12, 23, at: 18 * 60));
      expect(read('agle shukravar'), on(2027, 1, 1));
      expect(read('shukravar ko'), on(2026, 12, 25));
      expect(read('3 din baad'), on(2026, 12, 26));
      expect(read('agle hafte'), on(2026, 12, 28));
      expect(read('kal subah 10 baje'), on(2026, 12, 24, at: 10 * 60));
      expect(read('kal shaam 5 baje'), on(2026, 12, 24, at: 17 * 60));
    });

    test('in Hindi', () {
      expect(read('कल'), on(2026, 12, 24));
      expect(read('परसों'), on(2026, 12, 25));
      expect(read('अगले सोमवार'), on(2026, 12, 28));
      expect(read('३ दिन बाद'), on(2026, 12, 26));
      expect(read('कल शाम 6 बजे'), on(2026, 12, 24, at: 18 * 60));
      expect(read('महीने के आखिर में'), on(2026, 12, 31));
    });
  });

  group('times', () {
    test('marked, on the 24-hour clock, and said alone', () {
      expect(
        read('7 Dec at 5 pm'),
        on(2027, 12, 7, at: 17 * 60, nextYear: true),
      );
      expect(read('tomorrow 5:30 pm'), on(2026, 12, 24, at: 17 * 60 + 30));
      expect(read('tomorrow 17:30'), on(2026, 12, 24, at: 17 * 60 + 30));
      expect(read('tomorrow at 5'), on(2026, 12, 24, at: 17 * 60));
      expect(read('tomorrow at 10'), on(2026, 12, 24, at: 10 * 60));
      expect(read('tomorrow 11 am'), on(2026, 12, 24, at: 11 * 60));
      expect(read('tomorrow 12 pm'), on(2026, 12, 24, at: 12 * 60));
      expect(read('tomorrow 12 am'), on(2026, 12, 24, at: 0));
      expect(read('tomorrow morning'), on(2026, 12, 24, at: 9 * 60));
      expect(read('Friday afternoon'), on(2026, 12, 25, at: 14 * 60));
      expect(read('tomorrow at noon'), on(2026, 12, 24, at: 12 * 60));
    });

    test('read 1 to 7 alone as the afternoon, and a dotted time as a time', () {
      expect(read('tomorrow at 7'), on(2026, 12, 24, at: 19 * 60));
      expect(read('tomorrow at 8'), on(2026, 12, 24, at: 8 * 60));
      expect(read('tomorrow 4.11 pm'), on(2026, 12, 24, at: 16 * 60 + 11));
    });

    test('an hour without am or pm that has gone today is the evening’s', () {
      expect(read('today at 9'), on(2026, 12, 23, at: 21 * 60));
      expect(read('at 9'), on(2026, 12, 23, at: 21 * 60));
      expect(read('aaj 9 baje'), on(2026, 12, 23, at: 21 * 60));
      expect(read('today at 9 am'), on(2026, 12, 23, at: 9 * 60));
      expect(read('today morning at 9'), on(2026, 12, 23, at: 9 * 60));
      expect(read('tomorrow at 9'), on(2026, 12, 24, at: 9 * 60));
      expect(
        readAskWhen('at 9', now: DateTime(2026, 12, 23, 22)),
        on(2026, 12, 24, at: 9 * 60),
      );
    });

    test('a time alone is today’s, or tomorrow’s once it has passed', () {
      expect(read('at 6 pm'), on(2026, 12, 23, at: 18 * 60));
      expect(read('at 9 am'), on(2026, 12, 24, at: 9 * 60));
    });

    test('a day without a time has none', () {
      expect(read('7th Dec')!.minute, isNull);
      expect(read('at 7 Dec')!.minute, isNull);
    });
  });

  test('a month on from a month’s last day is the next month’s last', () {
    expect(
      readAskWhen('in 1 month', now: DateTime(2027, 1, 31, 10)),
      on(2027, 2, 28),
    );
  });

  group('the model’s reading', () {
    test('is taken only when the app reads nothing', () {
      expect(
        read('on Diwali', modelDay: DateTime(2027, 10, 29), modelMinute: 600),
        on(2027, 10, 29, at: 600),
      );
      expect(
        read('tomorrow', modelDay: DateTime(2027, 3, 3)),
        on(2026, 12, 24),
      );
    });

    test('in the past or more than two years ahead is none', () {
      expect(read('on Diwali', modelDay: DateTime(2026, 11, 8)), isNull);
      expect(read('on Diwali', modelDay: DateTime(2029, 11, 8)), isNull);
      expect(
        read('on Diwali', modelDay: DateTime(2027, 10, 29), modelMinute: 9999),
        on(2027, 10, 29),
      );
      expect(read('on Diwali'), isNull);
    });
  });
}
