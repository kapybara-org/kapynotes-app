import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/core/region_time.dart';
import 'package:kapy_notes/ui/reminders/reminder_time.dart';

void main() {
  final today = DateTime(2025, 11, 19);

  void clock(bool use24Hour) {
    RegionTime.current.value = RegionTime(use24Hour: use24Hour);
    addTearDown(() => RegionTime.current.value = const RegionTime());
  }

  group('a typed time', () {
    test('reads the ways people write one', () {
      expect(parseTypedTime('9'), 9 * 60);
      expect(parseTypedTime('930'), 9 * 60 + 30);
      expect(parseTypedTime('19:30'), 19 * 60 + 30);
      expect(parseTypedTime('1930'), 19 * 60 + 30);
      expect(parseTypedTime('9.30'), 9 * 60 + 30);
      expect(parseTypedTime(' 7:30 pm '), 19 * 60 + 30);
      expect(parseTypedTime('7:30 PM'), 19 * 60 + 30);
      expect(parseTypedTime('7pm'), 19 * 60);
      expect(parseTypedTime('7 p.m.'), 19 * 60);
      expect(parseTypedTime('10:00 AM'), 10 * 60);
      expect(parseTypedTime('12 am'), 0);
      expect(parseTypedTime('12 pm'), 12 * 60);
      expect(parseTypedTime('0:05'), 5);
    });

    test('names nothing when it is no time of day', () {
      for (final typed in [
        '',
        'nine',
        '24',
        '9:75',
        '13 pm',
        '0 am',
        '12345',
      ]) {
        expect(parseTypedTime(typed), isNull, reason: typed);
      }
    });
  });

  test('days count by the calendar across a clock change', () {
    // 14 Mar 2027 is the spring-forward day in New York: its midnight to
    // the next is 23 hours, which counted as elapsed time reads as no day.
    final sunday = DateTime(2027, 3, 14);
    expect(reminderDay(sunday, today: sunday), 'Today');
    expect(reminderDay(DateTime(2027, 3, 15), today: sunday), 'Tomorrow');
    expect(reminderDay(DateTime(2027, 3, 16), today: sunday), 'Tue 16');
    expect(
      reminderDay(DateTime(2027, 3, 15), today: DateTime(2027, 3, 14, 23, 30)),
      'Tomorrow',
    );
    expect(
      reminderDay(DateTime(2027, 3, 14), today: DateTime(2027, 3, 13)),
      'Tomorrow',
    );
    // And falling back on 7 Nov 2027, whose day is 25 hours long.
    expect(
      reminderDay(DateTime(2027, 11, 8), today: DateTime(2027, 11, 7)),
      'Tomorrow',
    );
    expect(
      reminderDay(DateTime(2027, 11, 9), today: DateTime(2027, 11, 7)),
      'Tue 9',
    );
  });

  group('words', () {
    test('a 24-hour clock', () {
      clock(true);
      expect(chipTime(15 * 60), '15:00');
      expect(chipTime(9 * 60 + 30), '9:30');
      expect(minuteTime(9 * 60), '9:00');
      expect(typedTimeHint(), 'Type 9 or 19:30');
      expect(reminderWhen(today, 15 * 60, today: today), 'Today at 15:00');
    });

    test('a 12-hour clock writes whole hours briefly on a chip only', () {
      clock(false);
      expect(chipTime(15 * 60), '3 PM');
      expect(chipTime(9 * 60), '9 AM');
      expect(chipTime(12 * 60), '12 PM');
      expect(chipTime(10 * 60 + 30), '10:30 AM');
      expect(minuteTime(15 * 60), '3:00 PM');
      expect(typedTimeHint(), 'Type 9 or 7:30 pm');
      expect(reminderWhen(today, 15 * 60, today: today), 'Today at 3:00 PM');
    });

    test('days, with today and tomorrow in lower case mid-sentence', () {
      clock(true);
      final tomorrow = DateTime(2025, 11, 20);
      final friday = DateTime(2025, 11, 21);
      expect(reminderDay(today, today: today), 'Today');
      expect(reminderDay(tomorrow, today: today), 'Tomorrow');
      expect(reminderDay(friday, today: today), 'Fri 21');
      expect(reminderDay(DateTime(2025, 12, 3), today: today), 'Wed 3 Dec');
      expect(reminderDay(DateTime(2026, 1, 5), today: today), 'Mon 5 Jan 2026');
      expect(reminderDay(today, today: today, midSentence: true), 'today');
      expect(
        reminderDay(tomorrow, today: today, midSentence: true),
        'tomorrow',
      );
      expect(reminderDay(friday, today: today, midSentence: true), 'Fri 21');
      expect(
        reminderWhen(tomorrow, 9 * 60, today: today, midSentence: true),
        'tomorrow at 9:00',
      );
      expect(reminderWhen(friday, 10 * 60, today: today), 'Fri 21 at 10:00');
    });
  });
}
