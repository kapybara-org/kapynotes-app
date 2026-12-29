import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kapy_notes/calendar/calendar_http.dart';
import 'package:kapy_notes/calendar/calendar_model.dart';
import 'package:kapy_notes/calendar/calendar_oauth.dart';
import 'package:kapy_notes/calendar/calendar_tokens.dart';
import 'package:kapy_notes/calendar/google_calendar.dart';

import 'calendar_fakes.dart';

final _work = calendar(googleAccount(), 'sam@rivera.studio', 'Work');

Map<String, Object?> _timed(
  String id, {
  String start = '2026-12-10T09:00:00+05:30',
  String end = '2026-12-10T09:30:00+05:30',
  Map<String, Object?> extra = const {},
}) => {
  'id': id,
  'status': 'confirmed',
  'summary': 'Standup $id',
  'start': {'dateTime': start},
  'end': {'dateTime': end},
  ...extra,
};

void main() {
  group('parsing', () {
    test('a room booked for the meeting is marked as one', () {
      final event = googleEvent(
        _timed(
          'e1',
          extra: {
            'attendees': [
              {'email': 'lee@rivera.studio', 'displayName': 'Lee'},
              {
                'email': 'c_188@resource.calendar.google.com',
                'displayName': 'Room 4',
                'resource': true,
              },
            ],
          },
        ),
        _work,
      )!;
      expect([for (final p in event.attendees) p.room], [false, true]);
    });

    test('a timed event, with its people and the person\'s answer', () {
      final event = googleEvent(
        _timed(
          'e1',
          extra: {
            'location': 'Room 4',
            'organizer': {'email': 'lee@rivera.studio', 'displayName': 'Lee'},
            'attendees': [
              {
                'email': 'sam@rivera.studio',
                'responseStatus': 'tentative',
                'self': true,
              },
              {
                'email': 'lee@rivera.studio',
                'displayName': 'Lee',
                'responseStatus': 'accepted',
              },
            ],
          },
        ),
        _work,
      )!;
      expect(event.kind, CalendarKind.google);
      expect(event.calendarId, 'sam@rivera.studio');
      expect(event.eventId, 'e1');
      expect(event.occurrence, isNull);
      expect(event.title, 'Standup e1');
      expect(event.start, DateTime.utc(2026, 12, 10, 3, 30));
      expect(event.end, DateTime.utc(2026, 12, 10, 4));
      expect(event.allDay, isFalse);
      expect(event.location, 'Room 4');
      expect(event.response, CalendarResponse.tentative);
      expect(event.organizer!.name, 'Lee');
      expect(event.attendees.map((a) => a.response), [
        CalendarResponse.tentative,
        CalendarResponse.accepted,
      ]);
      expect(event.attendees.first.self, isTrue);
    });

    test('an all-day event is the local days it covers', () {
      final event = googleEvent({
        'id': 'h',
        'summary': 'Holiday',
        'start': {'date': '2026-12-25'},
        'end': {'date': '2026-12-26'},
      }, _work)!;
      expect(event.allDay, isTrue);
      expect(event.start, DateTime.utc(2026, 12, 25));
      expect(event.end, DateTime.utc(2026, 12, 26));
    });

    test('an occurrence of a repeating event carries the series and its '
        'original start', () {
      final event = googleEvent(
        _timed(
          'series_20261210T033000Z',
          start: '2026-12-10T10:00:00Z',
          end: '2026-12-10T10:30:00Z',
          extra: {
            'recurringEventId': 'series',
            'originalStartTime': {'dateTime': '2026-12-10T03:30:00Z'},
          },
        ),
        _work,
      )!;
      expect(event.eventId, 'series');
      expect(event.occurrence, DateTime.utc(2026, 12, 10, 3, 30));
      expect(event.start, DateTime.utc(2026, 12, 10, 10));
      expect(event.key, contains('2026-12-10T03:30:00.000Z'));
    });

    test('cancelled and declined are said', () {
      expect(
        googleEvent({'id': 'x', 'status': 'cancelled'}, _work)!.cancelled,
        isTrue,
      );
      final declined = googleEvent(
        _timed(
          'd',
          extra: {
            'attendees': [
              {'email': 'me', 'responseStatus': 'declined', 'self': true},
            ],
          },
        ),
        _work,
      )!;
      expect(declined.response, CalendarResponse.declined);
    });

    test('the meeting link comes from Meet, then the words', () {
      final meet = googleEvent(
        _timed(
          'm',
          extra: {
            'hangoutLink': 'https://meet.google.com/abc-defg-hij',
            'conferenceData': {
              'entryPoints': [
                {'entryPointType': 'phone', 'uri': 'tel:+1-555'},
                {
                  'entryPointType': 'video',
                  'uri': 'https://meet.google.com/abc-defg-hij',
                },
              ],
            },
          },
        ),
        _work,
      )!;
      expect(meet.videoLink.toString(), 'https://meet.google.com/abc-defg-hij');
      final zoom = googleEvent(
        _timed(
          'z',
          extra: {
            'description':
                'Agenda: https://example.com/doc\nJoin: '
                'https://acme.zoom.us/j/123456789?pwd=abc.',
          },
        ),
        _work,
      )!;
      expect(
        zoom.videoLink.toString(),
        'https://acme.zoom.us/j/123456789?pwd=abc',
      );
      expect(googleEvent(_timed('none'), _work)!.videoLink, isNull);
    });

    test('a video entry point outside Meet, Teams and Zoom is not a link', () {
      final odd = googleEvent(
        _timed(
          'o',
          extra: {
            'conferenceData': {
              'entryPoints': [
                {'entryPointType': 'video', 'uri': 'https://example.com/join'},
              ],
            },
          },
        ),
        _work,
      )!;
      expect(odd.videoLink, isNull);
    });

    test('working-location markers and timeless entries are left out', () {
      expect(
        googleEvent(
          _timed('w', extra: {'eventType': 'workingLocation'}),
          _work,
        ),
        isNull,
      );
      expect(googleEvent({'id': 'n', 'summary': 'x'}, _work), isNull);
    });

    test('the calendar list: names, colours, and what Google shows', () {
      final list = [
        googleCalendar({
          'id': 'sam@rivera.studio',
          'summary': 'sam@rivera.studio',
          'summaryOverride': 'Work',
          'backgroundColor': '#6d88be',
          'primary': true,
        }, accountId: 'g-1'),
        googleCalendar({
          'id': 'holidays',
          'summary': 'Holidays in India',
          'selected': false,
        }, accountId: 'g-1'),
        googleCalendar({'id': 'gone', 'deleted': true}, accountId: 'g-1'),
      ];
      expect(list[0]!.name, 'Work');
      expect(list[0]!.color, work);
      expect(list[0]!.shownByDefault, isTrue);
      expect(list[1]!.shownByDefault, isFalse);
      expect(list[2], isNull);
    });
  });

  group('reading', () {
    late List<Uri> asked;
    late List<Object> replies;

    Future<GoogleCalendarReader> reader() async {
      final keychain = MemorySecureStore();
      final tokens = CalendarTokenStore(keychain);
      await tokens.put(
        StoredCalendarAccount(
          account: googleAccount(),
          refreshToken: 'r',
          accessToken: 'a',
          expiresAt: DateTime.utc(2100),
        ),
      );
      final client = MockClient((request) async {
        asked.add(request.url);
        final reply = replies.removeAt(0);
        if (reply is int) return http.Response('{}', reply);
        return http.Response(jsonEncode(reply), 200);
      });
      return GoogleCalendarReader(
        CalendarHttp(
          provider: testProvider(CalendarKind.google),
          accountKey: googleAccount().key,
          tokens: tokens,
          signIn: CalendarSignIn(client: client),
          client: client,
          pause: (_) async {},
        ),
        accountId: 'g-1',
      );
    }

    final window = CalendarWindow(
      DateTime.utc(2026, 12, 3),
      DateTime.utc(2027, 1, 21),
    );

    setUp(() {
      asked = [];
      replies = [];
    });

    test('pages through the calendar list', () async {
      replies.addAll([
        {
          'items': [
            {'id': 'a', 'summary': 'A'},
          ],
          'nextPageToken': 'p2',
        },
        {
          'items': [
            {'id': 'b', 'summary': 'B'},
          ],
        },
      ]);
      final list = await (await reader()).calendars();
      expect(list.map((c) => c.name), ['A', 'B']);
      expect(asked[1].queryParameters['pageToken'], 'p2');
    });

    test('a first read is bounded by the window; later ones send only the '
        'sync token', () async {
      final google = await reader();
      replies.addAll([
        {
          'items': [_timed('e1')],
          'nextPageToken': 'p2',
        },
        {
          'items': [_timed('e2')],
          'nextSyncToken': 'sync-1',
        },
      ]);
      var events = await google.events(_work, window);
      expect(events.map((e) => e.eventId), unorderedEquals(['e1', 'e2']));
      final first = asked.first;
      expect(first.pathSegments, [
        'calendar',
        'v3',
        'calendars',
        'sam@rivera.studio',
        'events',
      ]);
      expect(first.queryParameters['singleEvents'], 'true');
      expect(first.queryParameters['timeMin'], '2026-12-03T00:00:00.000Z');
      expect(first.queryParameters['timeMax'], '2027-01-21T00:00:00.000Z');
      expect(first.queryParameters.containsKey('syncToken'), isFalse);
      expect(first.queryParameters['fields'], contains('iCalUID'));
      expect(asked[1].queryParameters['pageToken'], 'p2');

      replies.add({
        'items': [
          {'id': 'e1', 'status': 'cancelled'},
          _timed(
            'e3',
            start: '2026-12-11T09:00:00Z',
            end: '2026-12-11T10:00:00Z',
          ),
          _timed(
            'far',
            start: '2028-01-01T09:00:00Z',
            end: '2028-01-01T10:00:00Z',
          ),
        ],
        'nextSyncToken': 'sync-2',
      });
      events = await google.events(_work, window);
      expect(events.map((e) => e.eventId), unorderedEquals(['e2', 'e3']));
      final later = asked.last.queryParameters;
      expect(later['syncToken'], 'sync-1');
      expect(later['singleEvents'], 'true');
      expect(later.containsKey('timeMin'), isFalse);
      expect(later.containsKey('timeMax'), isFalse);
    });

    test(
      'a 410 for a stale sync token starts again with a bounded read',
      () async {
        final google = await reader();
        replies.addAll([
          {
            'items': [_timed('e1')],
            'nextSyncToken': 'sync-1',
          },
          410,
          {
            'items': [_timed('e9')],
            'nextSyncToken': 'sync-9',
          },
        ]);
        await google.events(_work, window);
        final events = await google.events(_work, window);
        expect(events.map((e) => e.eventId), ['e9']);
        expect(asked[1].queryParameters['syncToken'], 'sync-1');
        expect(asked[2].queryParameters.containsKey('syncToken'), isFalse);
        expect(asked[2].queryParameters['timeMin'], isNotNull);
      },
    );

    test('a new window reads it whole', () async {
      final google = await reader();
      replies.addAll([
        {'items': <Object>[], 'nextSyncToken': 'sync-1'},
        {'items': <Object>[], 'nextSyncToken': 'sync-2'},
      ]);
      await google.events(_work, window);
      await google.events(
        _work,
        CalendarWindow(DateTime.utc(2026, 12, 4), DateTime.utc(2027, 1, 22)),
      );
      expect(asked[1].queryParameters['timeMin'], '2026-12-04T00:00:00.000Z');
    });
  });
}
