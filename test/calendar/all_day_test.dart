import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/calendar/apple_calendar.dart';
import 'package:kapy_notes/calendar/calendar_model.dart';
import 'package:kapy_notes/calendar/google_calendar.dart';
import 'package:kapy_notes/calendar/outlook_calendar.dart';

import 'calendar_fakes.dart';

/// All-day events are dates, never instants: the same dates whatever zone
/// the computer is in. Nothing here may depend on the zone the test runs
/// in, so run this file under a zone east of UTC and one west of it too:
///
///     TZ=Asia/Kolkata flutter test test/calendar/all_day_test.dart
///     TZ=America/Los_Angeles flutter test test/calendar/all_day_test.dart
void main() {
  final christmas = DateTime.utc(2026, 12, 25);
  final boxingDay = DateTime.utc(2026, 12, 26);

  test('Google\'s start.date and end.date are kept as they are', () {
    final event = googleEvent({
      'id': 'h',
      'start': {'date': '2026-12-25'},
      'end': {'date': '2026-12-26'},
    }, calendar(googleAccount(), 'c', 'C'))!;
    expect(event.allDay, isTrue);
    expect((event.start, event.end), (christmas, boxingDay));
    expect(event.start.isUtc, isTrue);
  });

  test('Graph\'s all-day midnights are the dates, even when moved off '
      'midnight east or west of UTC', () {
    final outlook = calendar(outlookAccount, 'c', 'C');
    CalendarEvent read(String start, String end) => outlookEvent({
      'id': 'h',
      'isAllDay': true,
      'start': {'dateTime': start, 'timeZone': 'UTC'},
      'end': {'dateTime': end, 'timeZone': 'UTC'},
    }, outlook)!;
    for (final (start, end) in const [
      ('2026-12-25T00:00:00.0000000', '2026-12-26T00:00:00.0000000'),
      // Made in India, its midnights written in UTC.
      ('2026-12-24T18:30:00.0000000', '2026-12-25T18:30:00.0000000'),
      // Made in California, likewise.
      ('2026-12-25T08:00:00.0000000', '2026-12-26T08:00:00.0000000'),
    ]) {
      final event = read(start, end);
      expect((event.start, event.end), (christmas, boxingDay), reason: start);
    }
  });

  test('EventKit\'s dates come over as Calendar shows them', () {
    final event = appleEvent({
      'id': 'h',
      'calendar': 'c',
      'title': 'Christmas',
      'start': '2026-12-24T18:30:00Z',
      'end': '2026-12-25T18:29:59Z',
      'allDay': true,
      'startDay': '2026-12-25',
      'endDay': '2026-12-26',
    })!;
    expect((event.start, event.end), (christmas, boxingDay));
    expect(
      appleEvent({
        'id': 'h',
        'calendar': 'c',
        'start': '2026-12-24T18:30:00Z',
        'allDay': true,
      }),
      isNull,
    );
  });

  test('an all-day event falls on the local days a range covers', () {
    final holiday = event(
      calendar(googleAccount(), 'c', 'C'),
      'h',
      christmas,
      length: const Duration(days: 1),
      allDay: true,
    );
    bool onDay(int day) =>
        holiday.overlaps(DateTime(2026, 12, day), DateTime(2026, 12, day + 1));
    expect(
      [for (var day = 23; day <= 27; day++) onDay(day)],
      [false, false, true, false, false],
    );
    expect(
      holiday.overlaps(DateTime(2026, 12, 25, 23), DateTime(2026, 12, 26, 1)),
      isTrue,
    );
    expect(
      holiday.overlaps(DateTime(2026, 12, 21), DateTime(2026, 12, 28)),
      isTrue,
    );
  });
}
