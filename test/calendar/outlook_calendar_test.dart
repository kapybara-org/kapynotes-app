import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:kapy_notes/calendar/calendar_http.dart';
import 'package:kapy_notes/calendar/calendar_model.dart';
import 'package:kapy_notes/calendar/calendar_oauth.dart';
import 'package:kapy_notes/calendar/calendar_tokens.dart';
import 'package:kapy_notes/calendar/outlook_calendar.dart';

import 'calendar_fakes.dart';

final _team = calendar(outlookAccount, 'AAMk=team', 'Team');

Map<String, Object?> _event(
  String id, {
  String start = '2026-12-10T09:00:00.0000000',
  String end = '2026-12-10T09:30:00.0000000',
  Map<String, Object?> extra = const {},
}) => {
  'id': id,
  'subject': 'Review $id',
  'isAllDay': false,
  'isCancelled': false,
  'type': 'singleInstance',
  'start': {'dateTime': start, 'timeZone': 'UTC'},
  'end': {'dateTime': end, 'timeZone': 'UTC'},
  'responseStatus': {'response': 'accepted'},
  ...extra,
};

void main() {
  group('parsing', () {
    test('a room booked for the meeting is marked as one', () {
      final event = outlookEvent(
        _event(
          'e1',
          extra: {
            'attendees': [
              {
                'emailAddress': {'name': 'Sam', 'address': 'sam@acme.com'},
                'type': 'required',
              },
              {
                'emailAddress': {'name': 'Room 2', 'address': 'room2@acme.com'},
                'type': 'resource',
              },
            ],
          },
        ),
        _team,
      )!;
      expect([for (final p in event.attendees) p.room], [false, true]);
    });

    test('a timed event in UTC, with Graph\'s seven-digit fractions', () {
      final event = outlookEvent(
        _event(
          'e1',
          extra: {
            'location': {'displayName': 'Room 2'},
            'organizer': {
              'emailAddress': {'name': 'Ana', 'address': 'ana@acme.com'},
            },
            'attendees': [
              {
                'emailAddress': {'name': 'Sam', 'address': 'sam@acme.com'},
                'status': {'response': 'tentativelyAccepted'},
              },
            ],
          },
        ),
        _team,
      )!;
      expect(event.start, DateTime.utc(2026, 12, 10, 9));
      expect(event.end, DateTime.utc(2026, 12, 10, 9, 30));
      expect(event.title, 'Review e1');
      expect(event.location, 'Room 2');
      expect(event.organizer!.email, 'ana@acme.com');
      expect(event.attendees.single.response, CalendarResponse.tentative);
      expect(event.response, CalendarResponse.accepted);
      expect(event.occurrence, isNull);
    });

    test('an occurrence names its series and original start', () {
      final event = outlookEvent(
        _event(
          'occ-1',
          start: '2026-12-10T11:00:00.0000000',
          extra: {
            'type': 'occurrence',
            'seriesMasterId': 'series',
            'originalStart': '2026-12-10T09:00:00Z',
          },
        ),
        _team,
      )!;
      expect(event.eventId, 'series');
      expect(event.occurrence, DateTime.utc(2026, 12, 10, 9));
    });

    test('cancelled, declined and organizing are said', () {
      expect(
        outlookEvent(
          _event('c', extra: {'isCancelled': true}),
          _team,
        )!.cancelled,
        isTrue,
      );
      expect(
        outlookEvent(
          _event(
            'd',
            extra: {
              'responseStatus': {'response': 'declined'},
            },
          ),
          _team,
        )!.response,
        CalendarResponse.declined,
      );
      expect(
        outlookEvent(
          _event('o', extra: {'isOrganizer': true}),
          _team,
        )!.response,
        CalendarResponse.organizer,
      );
    });

    test('the Teams link, or one in the words', () {
      final teams = outlookEvent(
        _event(
          't',
          extra: {
            'onlineMeeting': {
              'joinUrl':
                  'https://teams.microsoft.com/l/meetup-join/19%3ameeting_x',
            },
          },
        ),
        _team,
      )!;
      expect(teams.videoLink!.host, 'teams.microsoft.com');
      final zoom = outlookEvent(
        _event(
          'z',
          extra: {
            'body': {
              'contentType': 'text',
              'content': 'Dial in or join https://zoom.us/j/987654321',
            },
          },
        ),
        _team,
      )!;
      expect(zoom.videoLink.toString(), 'https://zoom.us/j/987654321');
      expect(
        outlookEvent(
          _event(
            'x',
            extra: {
              'location': {'displayName': 'https://example.com/not-a-call'},
            },
          ),
          _team,
        )!.videoLink,
        isNull,
      );
    });

    test('calendars: hex colour, then the named one', () {
      expect(
        outlookCalendar({
          'id': 'a',
          'name': 'Calendar',
          'hexColor': '#9C77B4',
        }, accountId: 'o-1')!.color,
        team,
      );
      expect(
        outlookCalendar({
          'id': 'b',
          'name': 'Team',
          'hexColor': '',
          'color': 'lightBlue',
        }, accountId: 'o-1')!.color,
        work,
      );
    });

    test('only links back to Graph over https are followed', () {
      expect(graphLink('https://graph.microsoft.com/v1.0/x'), isNotNull);
      expect(graphLink('http://graph.microsoft.com/v1.0/x'), isNull);
      expect(graphLink('https://evil.example/v1.0/x'), isNull);
      expect(graphLink('https://graph.microsoft.com.evil.example/x'), isNull);
      expect(graphLink(3), isNull);
    });
  });

  group('reading', () {
    late List<http.Request> asked;
    late List<Object> replies;

    Future<OutlookCalendarReader> reader() async {
      final tokens = CalendarTokenStore(MemorySecureStore());
      await tokens.put(
        StoredCalendarAccount(
          account: outlookAccount,
          refreshToken: 'r',
          accessToken: 'a',
          expiresAt: DateTime.utc(2100),
        ),
      );
      final client = MockClient((request) async {
        asked.add(request);
        final reply = replies.removeAt(0);
        if (reply is int) return http.Response('{}', reply);
        return http.Response(jsonEncode(reply), 200);
      });
      return OutlookCalendarReader(
        CalendarHttp(
          provider: testProvider(CalendarKind.outlook),
          accountKey: outlookAccount.key,
          tokens: tokens,
          signIn: CalendarSignIn(client: client),
          client: client,
          pause: (_) async {},
        ),
        accountId: 'o-1',
      );
    }

    final window = CalendarWindow(
      DateTime.utc(2026, 12, 3),
      DateTime.utc(2027, 1, 21),
    );
    const next =
        'https://graph.microsoft.com/v1.0/me/calendars/x/calendarView/delta?\$skiptoken=s1';
    const delta =
        'https://graph.microsoft.com/v1.0/me/calendars/x/calendarView/delta?\$deltatoken=d1';

    setUp(() {
      asked = [];
      replies = [];
    });

    test(
      'a calendar view delta, page by page, then only what changed',
      () async {
        final outlook = await reader();
        replies.addAll([
          {
            'value': [_event('e1'), _event('e2')],
            '@odata.nextLink': next,
          },
          {
            'value': [_event('e3')],
            '@odata.deltaLink': delta,
          },
        ]);
        var events = await outlook.events(_team, window);
        expect(
          events.map((e) => e.eventId),
          unorderedEquals(['e1', 'e2', 'e3']),
        );
        final first = asked.first;
        expect(
          first.url.path,
          '/v1.0/me/calendars/AAMk=team/calendarView/delta',
        );
        expect(first.url.queryParameters, {
          'startDateTime': '2026-12-03T00:00:00.000Z',
          'endDateTime': '2027-01-21T00:00:00.000Z',
        });
        expect(first.headers['Prefer'], contains('outlook.timezone="UTC"'));
        expect(first.headers['Prefer'], contains('odata.maxpagesize=100'));
        expect(asked[1].url.toString(), next);

        replies.add({
          'value': [
            {
              'id': 'e1',
              '@removed': {'reason': 'deleted'},
            },
            _event('e2', extra: {'subject': 'Moved'}),
            _event('e4', extra: {'isCancelled': true}),
          ],
          '@odata.deltaLink': delta,
        });
        events = await outlook.events(_team, window);
        expect(events.map((e) => e.eventId), unorderedEquals(['e2', 'e3']));
        expect(events.firstWhere((e) => e.eventId == 'e2').title, 'Moved');
        expect(asked.last.url.toString(), delta);
      },
    );

    test('a 410 for a stale delta link starts a full round', () async {
      final outlook = await reader();
      replies.addAll([
        {
          'value': [_event('e1')],
          '@odata.deltaLink': delta,
        },
        410,
        {
          'value': [_event('e9')],
          '@odata.deltaLink': delta,
        },
      ]);
      await outlook.events(_team, window);
      final events = await outlook.events(_team, window);
      expect(events.map((e) => e.eventId), ['e9']);
      expect(asked[2].url.queryParameters['startDateTime'], isNotNull);
    });

    test('a next link pointing anywhere but Graph is not followed', () async {
      final outlook = await reader();
      replies.add({
        'value': [_event('e1')],
        '@odata.nextLink': 'https://evil.example/steal',
      });
      final events = await outlook.events(_team, window);
      expect(events.map((e) => e.eventId), ['e1']);
      expect(asked, hasLength(1));
    });

    test('calendars page through nextLink', () async {
      final outlook = await reader();
      replies.addAll([
        {
          'value': [
            {'id': 'a', 'name': 'Calendar'},
          ],
          '@odata.nextLink':
              'https://graph.microsoft.com/v1.0/me/calendars?\$skip=1',
        },
        {
          'value': [
            {'id': 'b', 'name': 'Team'},
          ],
        },
      ]);
      expect((await outlook.calendars()).map((c) => c.name), [
        'Calendar',
        'Team',
      ]);
    });
  });
}
