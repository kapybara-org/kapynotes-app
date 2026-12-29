import 'package:flutter_test/flutter_test.dart';
import 'package:kapy_notes/calendar/android_calendar.dart';
import 'package:kapy_notes/calendar/apple_calendar.dart';
import 'package:kapy_notes/calendar/google_calendar.dart';
import 'package:kapy_notes/calendar/outlook_calendar.dart';

import 'calendar_fakes.dart';

/// The id each calendar gives an event that every other calendar with the
/// same event knows it by, and which of the device's calendars an Exchange
/// or Outlook account holds.
void main() {
  test("Google's iCalUID", () {
    final work = calendar(googleAccount(), 'work', 'Work');
    final event = googleEvent({
      'id': 'e1_20261210T033000Z',
      'recurringEventId': 'e1',
      'originalStartTime': {'dateTime': '2026-12-10T09:00:00+05:30'},
      'iCalUID': 'e1@google.com',
      'start': {'dateTime': '2026-12-10T09:00:00+05:30'},
      'end': {'dateTime': '2026-12-10T09:30:00+05:30'},
    }, work)!;
    expect(event.sharedId, 'e1@google.com');
    expect(
      googleEvent({
        'id': 'e2',
        'start': {'dateTime': '2026-12-10T09:00:00Z'},
      }, work)!.sharedId,
      isNull,
    );
  });

  test("Outlook's iCalUId", () {
    final team = calendar(outlookAccount, 'team', 'Team');
    final event = outlookEvent({
      'id': 'AAMk=1',
      'iCalUId': '040000008200E00074C5B7101A82E00800000000ABC',
      'start': {'dateTime': '2026-12-10T09:00:00.0000000'},
      'end': {'dateTime': '2026-12-10T09:30:00.0000000'},
    }, team)!;
    expect(event.sharedId, '040000008200E00074C5B7101A82E00800000000ABC');
  });

  test('Apple Calendar marks a room booked for the meeting', () {
    final event = appleEvent({
      'id': 'A-1',
      'calendar': 'c',
      'title': 'Standup',
      'start': '2026-12-10T03:30:00Z',
      'end': '2026-12-10T04:00:00Z',
      'attendees': [
        {'name': 'Arjun', 'email': 'arjun@x.com', 'status': 'accepted'},
        {'name': 'Room 2', 'email': 'room2@x.com', 'room': true},
      ],
    })!;
    expect([for (final p in event.attendees) p.room], [false, true]);
  });

  test("Apple Calendar's external id, and its Exchange calendars", () {
    final event = appleEvent({
      'id': 'A-1',
      'calendar': 'c',
      'title': 'Standup',
      'start': '2026-12-10T03:30:00Z',
      'end': '2026-12-10T04:00:00Z',
      'sharedId': 'e1@google.com',
    })!;
    expect(event.sharedId, 'e1@google.com');
    expect(
      appleEvent({
        'id': 'A-2',
        'calendar': 'c',
        'start': '2026-12-10T03:30:00Z',
        'sharedId': null,
      })!.sharedId,
      isNull,
    );
    expect(
      appleCalendarInfo({
        'id': 'x',
        'name': 'Calendar',
        'group': 'Exchange',
        'groupKind': 'exchange',
      })!.exchange,
      isTrue,
    );
    expect(
      appleCalendarInfo({'id': 'y', 'groupKind': 'calDAV'})!.exchange,
      isFalse,
    );
  });

  test("Android's UID, and the accounts that sync Exchange or Outlook", () {
    final event = androidEvent({
      'id': '41',
      'calendar': '3',
      'begin': DateTime.utc(2026, 12, 10, 4).millisecondsSinceEpoch,
      'end': DateTime.utc(2026, 12, 10, 5).millisecondsSinceEpoch,
      'title': 'Standup',
      'uid': 'e1@google.com',
    })!;
    expect(event.sharedId, 'e1@google.com');
    for (final (type, exchange) in const [
      ('com.android.exchange', true),
      ('com.google.android.gm.exchange', true),
      ('com.samsung.android.exchange', true),
      ('com.microsoft.office.outlook.USER_ACCOUNT', true),
      ('com.google', false),
      ('LOCAL', false),
      (null, false),
    ]) {
      expect(
        androidCalendarInfo({
          'id': '7',
          'account': 'sam@acme.com',
          'accountType': type,
        })!.exchange,
        exchange,
        reason: type,
      );
    }
  });
}
